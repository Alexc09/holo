package com.holo.assistant

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.GLES20
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.ai.edge.litertlm.ActivationDataType
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Contents
import com.google.ai.edge.litertlm.Conversation
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.ai.edge.litertlm.ExperimentalApi
import com.google.ai.edge.litertlm.Message
import com.google.ai.edge.litertlm.MessageCallback
import com.google.ai.edge.litertlm.ModelInfo
import com.google.ai.edge.litertlm.SamplerConfig
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale
import java.util.concurrent.CancellationException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors

/// Phone AI (1.1.8, from holo v2): one prompt on LFM2.5 1.2B Instruct with Google's LiteRT-LM
/// (litertlm-android 0.19.1), over the "holo/local_llm" channel. Ported from
/// the holo bench's BenchLlm (v2-local-ai), which ran it on the S23 Ultra.
///
/// - Every job gets a fresh Engine and Conversation, closed after it: LFM
///   carries state between conversations on one engine in 0.19.1
///   (LiteRT-LM #3165).
/// - CPU: Backend.CPU(threads), the library's default activation type (fp16
///   by its own log). GPU: FP32 activations, never FP16 (FP16 garbles digits
///   on the Adreno 740, #4001).
/// - The XNNPack weight cache is written only with the model's size + 1 GB
///   free (TFLite aborts the whole process when that write hits a full disk);
///   one already written is always used.
/// - GPU: only when OpenCL loads and the GPU isn't an old Mali / Tensor
///   G1-G3 (as Google AI Edge Gallery's HardwareUtils.isOldMaliGpu). A
///   "GPU job running" marker (the process id) is written before the GPU
///   engine loads and removed once the answer is written. Still there at the
///   next start: the GPU is marked "crashed" only if that process died of a
///   crash (Android 11+ exit reasons; a swipe-away, low-memory kill or update
///   doesn't count), or, with no exit reason, after two such starts in a row.
///   "Detect again" (clearCrash) lifts a "crashed" verdict; the marker around
///   the next GPU job catches a real crash again. A GPU error (loading or
///   writing) reruns that job on the CPU and is remembered as "failed".
///   Both verdicts are kept per model file (gpu_unusable_<file>), so one
///   model's GPU failure leaves the GPU to the other.
/// - Cancel (rough notes) ends the message being written: LiteRT-LM reports
///   a CancellationException. A cancelled job returns {text: "", cancelled:
///   true}; it is never a GPU failure and never reruns on the CPU.
@OptIn(ExperimentalApi::class)
object LocalLlm {
    private const val TAG = "LocalLlm"
    private const val UNUSABLE_PREFIX = "gpu_unusable_"
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "holo-local-llm") }
    private val main = Handler(Looper.getMainLooper())
    private var cacheDir = ""
    private var stateDir: File? = null

    private fun marker() = File(stateDir, "gpu_loading")

    /// A GPU verdict for every model: only "crashed" or "failed" from builds
    /// before 2026-12-14, which didn't know the model. Still honoured.
    private fun unusable() = File(stateDir, "gpu_unusable")

    /// The GPU verdict for one model file ("failed" or "crashed"): a GPU
    /// failure of one model doesn't take the GPU from another.
    private fun unusable(model: String) = File(stateDir, "$UNUSABLE_PREFIX$model")
    private fun modelVerdicts(): Map<String, String> =
        stateDir?.listFiles()?.filter { it.isFile && it.name.startsWith(UNUSABLE_PREFIX) }
            ?.associate { f -> f.name.removePrefix(UNUSABLE_PREFIX) to (runCatching { f.readText().trim() }.getOrNull() ?: "").ifBlank { "failed" } }
            ?: emptyMap()

    /// Leftover markers in a row whose process exit reason wasn't known.
    private fun strikes() = File(stateDir, "gpu_strikes")

    /// Once per process (the first [attach], from MainActivity): a marker left
    /// by the last process means its GPU job never returned. The GPU is not used again only when that was a
    /// crash ([crashedLastTime]).
    fun onAppStart(context: Context) {
        val dir = File(context.applicationContext.filesDir, "local_llm").apply { mkdirs() }
        stateDir = dir
        cacheDir = context.applicationContext.cacheDir.path
        if (marker().exists()) {
            // Line 2: the model file whose GPU job it was (none from older builds).
            val model = runCatching { marker().readLines().getOrNull(1)?.trim() }.getOrNull()?.takeIf { it.isNotEmpty() }
            if (crashedLastTime(context)) markUnusable("crashed", model)
            marker().delete()
        }
    }

    /// Whether the process that left the marker died of a crash. Android 11+:
    /// its exit reason (REASON_CRASH_NATIVE / REASON_CRASH). Older, or no
    /// record of it: only the second leftover marker in a row counts.
    private fun crashedLastTime(context: Context): Boolean {
        val pid = runCatching { marker().readLines().first().trim().toInt() }.getOrNull()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && pid != null && pid > 1) {
            val exit = runCatching {
                context.getSystemService(ActivityManager::class.java)
                    ?.getHistoricalProcessExitReasons(context.packageName, pid, 1)
                    ?.firstOrNull()
            }.getOrNull()
            if (exit != null) {
                // Known: an older unknown-reason strike doesn't count on.
                strikes().delete()
                return exit.reason == ApplicationExitInfo.REASON_CRASH_NATIVE ||
                    exit.reason == ApplicationExitInfo.REASON_CRASH
            }
        }
        val n = (runCatching { strikes().readText().trim().toInt() }.getOrNull() ?: 0) + 1
        if (n >= 2) {
            strikes().delete()
            return true
        }
        runCatching { strikes().writeText("$n") }
        return false
    }

    fun attach(context: Context, messenger: BinaryMessenger) {
        if (stateDir == null) onAppStart(context)
        MethodChannel(messenger, "holo/local_llm").setMethodCallHandler { call, result -> onCall(call, result) }
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // Off the main thread: the first call reads the GPU's name
            // through a 1x1 offscreen GL context.
            "gpuStatus" -> Thread {
                val out = runCatching { gpuStatus() + hardware() }.getOrElse { gpuStatus() }
                main.post { result.success(out) }
            }.start()
            "generate" -> worker.execute {
                val id = call.argument<Number>("callId")?.toLong()
                runningCall = id
                try {
                    val out = generate(call)
                    main.post { result.success(out) }
                } catch (e: Throwable) {
                    Log.e(TAG, "${e.javaClass.simpleName}: ${e.message}", e)
                    val code = if (e is GreedyRefused) "greedy_refused" else "local_llm"
                    main.post { result.error(code, "${e.javaClass.simpleName}: ${e.message}", null) }
                } finally {
                    runningCall = null
                    // This call's cancel and any older stale ones.
                    if (id != null) cancelledCalls.removeIf { it <= id }
                }
            }
            // Rough notes' Cancel, for one call by its id: ends its message
            // being written (LiteRT-LM then reports a CancellationException).
            // A cancel that arrives before that call starts still applies to
            // it; one for a call that already ended never touches a later one.
            "cancel" -> {
                val id = call.argument<Number>("callId")?.toLong()
                if (id != null) cancelledCalls.add(id)
                if (id != null && id == runningCall) active?.let { runCatching { it.cancelProcess() } }
                result.success(null)
            }
            // A deleted model: its XNNPack caches go. On the worker, so it waits
            // for a job in progress and never deletes a cache in use.
            "dropCaches" -> {
                val file = call.argument<String>("file")
                worker.execute {
                    val n = if (file.isNullOrBlank()) 0 else dropCaches(file)
                    main.post { result.success(n) }
                }
            }
            // Detect again: a "crashed" verdict is lifted (a real "failed"
            // one stays); the marker around the next GPU job re-marks a crash.
            "clearCrash" -> {
                runCatching { if (unusable().readText().trim() == "crashed") unusable().delete() }
                modelVerdicts().filterValues { it == "crashed" }.keys.forEach { unusable(it).delete() }
                strikes().delete()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /// LiteRT-LM 0.19.1's XNNPack cache name for a model file:
    /// <file>_<mtime s>_<size>.xnnpack_cache.
    private val cacheName = Regex("""^(.+)_\d+_\d+\.xnnpack_cache$""")

    /// Deletes the XNNPack caches of the model file [fileName] in the cache
    /// dir, except [keep] (the one the job starting now uses). Only on the
    /// worker thread: no job runs meanwhile, so no cache in use goes.
    /// Returns how many went.
    private fun dropCaches(fileName: String, keep: String? = null): Int {
        var n = 0
        File(cacheDir).listFiles()?.forEach { f ->
            val owner = cacheName.matchEntire(f.name)?.groupValues?.get(1)
            if (f.isFile && owner == fileName && f.name != keep && f.delete()) n++
        }
        if (n > 0) Log.i(TAG, "Dropped $n old weight cache(s) of $fileName")
        return n
    }

    /// Remembers [reason] for the model file [model] (for every model when
    /// it isn't known: a marker from an older build).
    private fun markUnusable(reason: String, model: String?) {
        runCatching { (if (model == null) unusable() else unusable(model)).writeText(reason) }
    }

    /// {available, reason, failedModels}: reason is null when available, else
    /// "noOpenCl", "oldGpu", or why an earlier GPU load failed for every
    /// model. failedModels: model file → "failed" / "crashed", the models
    /// whose own GPU run failed (the rest may still use the GPU). With
    /// [model], available also needs that model's GPU run not to have failed.
    private fun gpuStatus(model: String? = null): Map<String, Any?> {
        val broken = runCatching { unusable().takeIf { it.exists() }?.readText() }.getOrNull()
        val reason = when {
            broken != null -> broken.ifBlank { "failed" }
            !openClLoads() -> "noOpenCl"
            isOldGpu() -> "oldGpu"
            else -> null
        }
        val failed = modelVerdicts()
        val ok = reason == null && (model == null || model !in failed)
        return mapOf("available" to ok, "reason" to reason, "failedModels" to failed)
    }

    /// What the Local inference page names: the GPU renderer ("Adreno (TM)
    /// 740"), the SoC (Build.SOC_MODEL "SM8550" on Android 12+) and the core
    /// count. The OpenCL version isn't readable without native code: null.
    private fun hardware(): Map<String, Any?> = mapOf(
        "renderer" to glRenderer(),
        "openClVersion" to null,
        "socManufacturer" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Build.SOC_MANUFACTURER else null,
        "socModel" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Build.SOC_MODEL else null,
        "hardware" to Build.HARDWARE,
        "cpuCores" to Runtime.getRuntime().availableProcessors(),
    )

    /// The conversation writing now ("cancel" ends it).
    @Volatile private var active: Conversation? = null

    /// The generate call on the worker now (Dart's call id), and the ids
    /// "cancel" named (kept until that call ends).
    @Volatile private var runningCall: Long? = null
    private val cancelledCalls = java.util.concurrent.ConcurrentHashMap.newKeySet<Long>()

    /// The running call was cancelled.
    private val cancelRequested get() = runningCall?.let { it in cancelledCalls } ?: false

    @Volatile private var renderer: String? = null
    @Volatile private var rendererRead = false

    /// GL_RENDERER from a throwaway 1x1 pbuffer context, read once. The EGL
    /// display isn't terminated: it is shared with Flutter's renderer.
    @Synchronized
    private fun glRenderer(): String? {
        if (rendererRead) return renderer
        rendererRead = true
        renderer = runCatching {
            val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            val version = IntArray(2)
            check(EGL14.eglInitialize(display, version, 0, version, 1))
            val attribs = intArrayOf(
                EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
                EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT,
                EGL14.EGL_NONE,
            )
            val configs = arrayOfNulls<EGLConfig>(1)
            val count = IntArray(1)
            check(EGL14.eglChooseConfig(display, attribs, 0, configs, 0, 1, count, 0) && count[0] > 0)
            val config = configs[0]!!
            val ctx = EGL14.eglCreateContext(
                display, config, EGL14.EGL_NO_CONTEXT,
                intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0,
            )
            check(ctx != EGL14.EGL_NO_CONTEXT)
            val surface = EGL14.eglCreatePbufferSurface(
                display, config, intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0,
            )
            try {
                check(surface != EGL14.EGL_NO_SURFACE && EGL14.eglMakeCurrent(display, surface, surface, ctx))
                GLES20.glGetString(GLES20.GL_RENDERER)?.trim()?.takeIf { it.isNotEmpty() }
            } finally {
                EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                if (surface != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, surface)
                EGL14.eglDestroyContext(display, ctx)
            }
        }.onFailure { Log.w(TAG, "GPU name not read: ${it.message}") }.getOrNull()
        return renderer
    }

    private var openCl: Boolean? = null

    private fun openClLoads(): Boolean =
        openCl ?: runCatching { System.loadLibrary("OpenCL") }.isSuccess.also { openCl = it }

    /// Old Mali GPUs (Exynos / Mali, Tensor G1-G3 in the Pixel 6-8) are CPU
    /// only; Pixel 9 / Tensor G4 and later may use the GPU. After Google AI
    /// Edge Gallery's HardwareUtils.isOldMaliGpu.
    private fun isOldGpu(): Boolean {
        val model = Build.MODEL.lowercase(Locale.ROOT)
        val soc = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Build.SOC_MODEL.lowercase(Locale.ROOT) else ""
        val pixel = Regex("""pixel\s+(\d+)""").find(model)?.groupValues?.get(1)?.toIntOrNull() ?: 0
        val tensor = Regex("""tensor\s+g?(\d+)""").find(soc)?.groupValues?.get(1)?.toIntOrNull() ?: 0
        if (pixel >= 9 || tensor >= 4) return false
        if (pixel in 6..8 || tensor in 1..3) return true
        val combined = "${Build.HARDWARE} ${Build.BOARD} $soc".lowercase(Locale.ROOT)
        return "exynos" in combined || "mali" in combined
    }

    /// args: modelPath, backend "cpu" | "gpu", threads (CPU), maxTokens (KV
    /// cache: prompt + answer, clamped to the file's own context), prompt,
    /// system, maxOutput, callId (for "cancel"). Returns text, the backend that ran, fellBackToCpu
    /// and gpuError when the GPU failed, and the seconds it took.
    private fun generate(call: MethodCall): Map<String, Any?> {
        val modelPath = call.argument<String>("modelPath")!!
        val prompt = call.argument<String>("prompt")!!
        val system = call.argument<String>("system")
        val maxOutput = call.argument<Int>("maxOutput")
        val threads = call.argument<Int>("threads") ?: 0
        val requested = call.argument<Int>("maxTokens")
        val fileCtx = runCatching { ModelInfo.from(modelPath).use { it.maxContextTokens() } }.getOrNull()
        val maxTokens = if (requested != null && fileCtx != null && fileCtx in 1 until requested) fileCtx else requested
        val model = File(modelPath)
        // LiteRT-LM 0.19.1 names the cache <file>_<mtime s>_<size>.xnnpack_cache.
        // One already written is read, not written, so it needs no free space;
        // without it every prefill size packs its own weights (2.6–2.9 GB RSS,
        // killed for low memory). A new one needs the model's size + 1 GB free.
        val cached = File(cacheDir, "${model.name}_${model.lastModified() / 1000}_${model.length()}.xnnpack_cache")
        // Caches of an older file of this model (another mtime or size) are
        // never read again: they go (Qwen's is about 760 MB).
        dropCaches(model.name, keep = cached.name)
        val useCache = (cached.isFile && cached.length() > 0) ||
            File(cacheDir).usableSpace > model.length() + (1L shl 30)
        fun config(gpu: Boolean) = EngineConfig(
            modelPath = modelPath,
            backend = if (gpu) Backend.GPU() else Backend.CPU(threadCount = threads.takeIf { it > 0 }),
            maxNumTokens = maxTokens,
            cacheDir = if (useCache) cacheDir else ":nocache",
            // FP32 on the GPU (the default there is FP16, #4001). The CPU is left
            // unset: 0.19.1 then logs "System's default activation type for Text
            // decoder is fp16" (text in liblitertlm_jni.so). Whether XNNPack
            // really computes in FP16 depends on the CPU; not confirmed here.
            // Every CPU eval and phone test ran with this default.
            activationDataType = if (gpu) ActivationDataType.FLOAT32 else null,
        )

        // Greedy, as in training and every eval; a backend that refuses it
        // fails the job (GreedyRefused) instead of writing with another sampler.
        val greedy = SamplerConfig(topK = 1, topP = 1.0, temperature = 1.0, seed = 0)
        /// Loads [gpu]'s engine, runs the prompt, closes it: (text, loadSec, wallSec).
        fun run(gpu: Boolean): Triple<String, Double, Double> {
            val t0 = System.nanoTime()
            val e = Engine(config(gpu))
            try {
                e.initialize()
                // Cancelled while loading: nothing is sent.
                if (cancelRequested) throw CancellationException("Cancelled")
                val loadSec = (System.nanoTime() - t0) / 1e9
                fun conv(sampler: SamplerConfig?) = e.createConversation(
                    ConversationConfig(
                        systemInstruction = system?.let { Contents.of(it) },
                        samplerConfig = sampler,
                        maxOutputToken = maxOutput,
                    ),
                )
                // Never the engine's own sampler instead: every local text
                // model was trained and checked with greedy decoding only.
                val c = try {
                    conv(greedy)
                } catch (t: Throwable) {
                    Log.e(TAG, "Greedy decoding refused (${if (gpu) "GPU" else "CPU"}); not running with another sampler", t)
                    throw GreedyRefused("${t.javaClass.simpleName}: ${t.message}")
                }
                val t1 = System.nanoTime()
                active = c
                val text = try {
                    c.use {
                        // A cancel after the check above found no conversation to end.
                        if (cancelRequested) throw CancellationException("Cancelled")
                        send(it, prompt)
                    }
                } finally {
                    active = null
                }
                return Triple(text, loadSec, (System.nanoTime() - t1) / 1e9)
            } finally {
                runCatching { e.close() }
            }
        }

        var out: Triple<String, Double, Double>? = null
        var gpuError: String? = null
        fun cancelled(t: Throwable) = cancelRequested || t is CancellationException
        /// A cancelled job: no text, not a GPU failure (fellBackToCpu only
        /// when the GPU had already failed before the cancel).
        fun cancelledReply() = mapOf(
            "text" to "",
            "cancelled" to true,
            "backend" to null,
            "fellBackToCpu" to (gpuError != null),
            "gpuError" to gpuError,
        )
        // Cancelled before it started: nothing loads.
        if (cancelRequested) return cancelledReply()
        if (call.argument<String>("backend") == "gpu" && gpuStatus(model.name)["available"] == true) {
            // The marker (this process's id, then the model file) covers the
            // whole GPU job, loading and writing.
            runCatching { marker().writeText("${android.os.Process.myPid()}\n${model.name}") }
            try {
                out = run(gpu = true)
                strikes().delete()
            } catch (t: Throwable) {
                if (cancelled(t)) return cancelledReply()
                Log.e(TAG, "GPU job failed, using the CPU", t)
                gpuError = "${t.javaClass.simpleName}: ${t.message}"
                markUnusable("failed", model.name)
            } finally {
                marker().delete()
            }
        }
        val gpu = out != null
        val (text, loadSec, wallSec) = out ?: try {
            run(gpu = false)
        } catch (t: Throwable) {
            if (cancelled(t)) return cancelledReply()
            throw t
        }
        return mapOf(
            "text" to text,
            "backend" to if (gpu) "gpu" else "cpu",
            "fellBackToCpu" to (gpuError != null),
            "gpuError" to gpuError,
            "loadSec" to loadSec,
            "wallSec" to wallSec,
            "cacheUsed" to useCache,
        )
    }

    /// Streams one message and returns its whole text; throws the engine's error.
    private fun send(c: Conversation, text: String): String {
        val sb = StringBuilder()
        val done = CountDownLatch(1)
        var error: Throwable? = null
        c.sendMessageAsync(
            text,
            object : MessageCallback {
                override fun onMessage(message: Message) {
                    synchronized(sb) { sb.append(message.toString()) }
                }

                override fun onDone() {
                    done.countDown()
                }

                override fun onError(throwable: Throwable) {
                    error = throwable
                    done.countDown()
                }
            },
        )
        done.await()
        error?.let { throw it }
        return synchronized(sb) { sb.toString() }
    }
}

/// The engine refused greedy decoding (topK 1). The job fails rather than run
/// with the engine's default sampler: the local text models were trained and
/// checked with greedy decoding only. On the GPU it counts as a GPU failure
/// (the CPU runs the job); on the CPU it reaches Dart as a PlatformException
/// with code "greedy_refused".
class GreedyRefused(message: String) : Exception("Greedy decoding refused: $message")
