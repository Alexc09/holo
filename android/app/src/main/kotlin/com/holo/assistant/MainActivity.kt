package com.holo.assistant

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import android.util.Log
import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.view.animation.LinearInterpolator
import android.view.animation.PathInterpolator
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngine.EngineLifecycleListener
import io.flutter.plugin.common.MethodChannel
import com.pravera.flutter_foreground_task.service.ForegroundService
import java.io.File

class MainActivity : FlutterActivity() {

    /// Work outlives this activity. While Dart says some runs (setKeepAlive,
    /// sent by RecordingHost: a recording, a phone model download or any
    /// BackgroundWorkKeeper job, such as a cloud or phone transcription, its
    /// tags or a summary): finish() (Back at the root, SystemNavigator.pop)
    /// moves holo to the background instead, and a destroyed activity (swiped
    /// from Recents) leaves its Flutter engine running, so the work keeps
    /// going, kept alive by the foreground service. The next MainActivity
    /// attaches to that engine (provideFlutterEngine) instead of starting a
    /// second Dart isolate that knows nothing of the work. Once nothing runs,
    /// the default returns: the engine ends with its activity.
    companion object {
        @Volatile private var keepAlive = false
        /// A recording or a model download, which "Restart holo" must not cut off.
        @Volatile private var restartBlocked = false
        /// The engine the current or last MainActivity used, until it is destroyed.
        private var liveEngine: FlutterEngine? = null
        /// [liveEngine] has no activity (its last one was destroyed while kept alive).
        private var liveEngineDetached = false
        /// [liveEngine]'s Dart side has called dartReady.
        private var liveEngineDartReady = false
    }

    private var reusedEngine = false

    private val channelName = "holo/hotkey"
    // Fired by the home-screen widgets to toggle recording without showing UI.
    private val toggleAction = "com.holo.assistant.HOTKEY_TOGGLE"
    private val openRecordingAction = "com.holo.assistant.OPEN_RECORDING"
    private val jobsChannelId = "holo_jobs"
    private var channel: MethodChannel? = null
    private var pendingToggle = false
    private var pendingRecordingId: String? = null
    private var pendingAsk = false
    // A widget toggle keeps holo in front until Dart's toggleDone: Android only lets a
    // microphone foreground service start from the foreground. If Dart never answers, hide
    // after this long, but only when the service is running (else stay visible).
    private val handler = Handler(Looper.getMainLooper())
    private val toggleHideTimeoutMs = 3000L
    private val hideFallback = Runnable {
        if (ForegroundService.isRunningServiceState.value) moveTaskToBack(true)
    }
    // "Save to device" folder picker (ACTION_OPEN_DOCUMENT_TREE).
    private val pickExportFolderRequest = 0x4801
    private var pendingFolderResult: MethodChannel.Result? = null
    private var previousExportFolder: String? = null
    // Document picker (ACTION_OPEN_DOCUMENT): audio import, restore, settings import.
    private val pickDocumentsRequest = 0x4802
    private var pendingDocumentsResult: MethodChannel.Result? = null
    // Set by Dart's cancelPickCopy: the copy in onDocumentsPicked stops at its
    // next block and deletes what it wrote.
    @Volatile private var pickCopyCancelled = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        installSplashExit()
        val launch = intent
        if (launch != null && isGuardedAction(launch)) {
            // Only a fresh launch acts. A restore after process death or a Recents relaunch
            // redelivers the original intent, which must not toggle or navigate again.
            val replay = savedInstanceState != null ||
                (launch.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
            if (!replay && IntentToken.isValid(this, launch)) {
                if (launch.action == toggleAction) {
                    pendingToggle = true
                } else {
                    pendingRecordingId = launch.getStringExtra("recording_id")
                }
            }
            // Neutralise it: a recreation reuses getIntent(), so it now reads as a plain launch.
            setIntent(Intent(launch).apply {
                action = Intent.ACTION_MAIN
                removeExtra(IntentToken.EXTRA)
                removeExtra("recording_id")
            })
        }
        if (reusedEngine) {
            // The engine kept running: no initial route and no new dartReady, so a
            // notification's "/transcript/<id>" or "/ask" and pending actions are delivered now.
            val route = intent?.getStringExtra("route")
            if (pendingRecordingId == null && route != null && transcriptRoute.matches(route)) {
                pendingRecordingId = route.removePrefix("/transcript/")
            }
            pendingAsk = pendingRecordingId == null && route == askRoute
            if (liveEngineDartReady) deliverPending()
        }
    }

    override fun provideFlutterEngine(context: android.content.Context): FlutterEngine? {
        // A destroyed engine is never handed back: its onEngineWillDestroy has
        // already cleared liveEngine (destroy() runs inside onDetach, on this
        // same main thread). A detached engine is still running even if its
        // work has ended since: nothing destroys it later.
        val engine = liveEngine ?: return null
        // Kept alive: also take it over from an activity that is still finishing.
        if (!keepAlive && !liveEngineDetached) return null
        reusedEngine = true
        return engine
    }

    /// Keep the engine (and the work in it) while kept alive; otherwise the
    /// default: it ends with this activity.
    override fun shouldDestroyEngineWithHost(): Boolean = !keepAlive

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)
        // Also set when the engine is destroyed next (not kept alive): its
        // onEngineWillDestroy then clears liveEngine, so nothing reuses it.
        if (flutterEngine === liveEngine) liveEngineDetached = true
    }

    /// Back at the root or SystemNavigator.pop while kept alive: to the
    /// background, like Home, instead of ending the activity.
    override fun finish() {
        if (keepAlive) {
            moveTaskToBack(true)
            return
        }
        super.finish()
    }

    private fun deliverPending() {
        if (pendingToggle) {
            pendingToggle = false
            fireToggle()
        }
        val id = pendingRecordingId
        if (id != null) {
            pendingRecordingId = null
            channel?.invokeMethod("onOpenRecording", id)
        }
        if (pendingAsk) {
            pendingAsk = false
            channel?.invokeMethod("onOpenAsk", null)
        }
    }

    /// Cold-start `route` extra (FlutterActivity's initial route). MainActivity is exported, so
    /// only what holo's own notifications send is kept: "/" and "/transcript/<uuid>" (the
    /// background-work notification) and "/record" (the recording notification; the recorder
    /// only attaches to a running recording when opened this way). Anything else falls back
    /// to the app's normal first screen.
    override fun getInitialRoute(): String? {
        val route = super.getInitialRoute() ?: return null
        return if (route == "/" || route == "/record" || transcriptRoute.matches(route)) route else null
    }

    /// Ask across recordings, while holo answers a question there. Only for a running
    /// engine: a cold start has no answer to show and opens Home ([getInitialRoute]).
    private val askRoute = "/ask"

    private val transcriptRoute =
        Regex("^/transcript/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")

    /// HOTKEY_TOGGLE / OPEN_RECORDING. MainActivity is exported, so these actions alone prove
    /// nothing; callers act on them only with a valid [IntentToken].
    private fun isGuardedAction(intent: Intent) =
        intent.action == toggleAction || intent.action == openRecordingAction

    /// Android 12+ splash exit: the Voice-bars mark shrinks a little and fades (200 ms, ease-out),
    /// then the plain splash colour lifts (160 ms) so Home appears under nothing but the background.
    /// Replaces the system default, which cross-fades the whole splash (icon included) over Home.
    private fun installSplashExit() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        splashScreen.setOnExitAnimationListener { view ->
            // One ValueAnimator drives both parts. It honours the system animator scale (0 = instant cut).
            val easeOut = PathInterpolator(0.23f, 1f, 0.32f, 1f)
            val icon = view.iconView
            ValueAnimator.ofFloat(0f, 260f).apply {
                duration = 260
                interpolator = LinearInterpolator()
                addUpdateListener {
                    val ms = it.animatedValue as Float
                    val i = easeOut.getInterpolation((ms / 200f).coerceIn(0f, 1f))
                    icon?.scaleX = 1f - 0.1f * i
                    icon?.scaleY = 1f - 0.1f * i
                    icon?.alpha = 1f - i
                    view.alpha = 1f - easeOut.getInterpolation(((ms - 100f) / 160f).coerceIn(0f, 1f))
                }
                addListener(object : AnimatorListenerAdapter() {
                    override fun onAnimationEnd(animation: Animator) = view.remove()
                })
                start()
            }
        }
    }

    /// Android 13+: the system splash follows the app theme (not the system dark mode).
    /// Returns false when unsupported or the id is unknown (Android 12 and below keep the
    /// light/night LaunchTheme splash).
    private fun applySplashTheme(themeId: String?): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        val style = when (themeId) {
            "light" -> R.style.HoloSplash_light
            "pastel" -> R.style.HoloSplash_pastel
            "pastelCandy" -> R.style.HoloSplash_pastelCandy
            "loom" -> R.style.HoloSplash_loom
            "darkGlass" -> R.style.HoloSplash_darkGlass
            "midnight" -> R.style.HoloSplash_midnight
            "opal" -> R.style.HoloSplash_opal
            else -> return false
        }
        splashScreen.setSplashScreenTheme(style)
        return true
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (isGuardedAction(intent)) {
            // Without the token it's a plain launch: the app comes forward, nothing else.
            if (!IntentToken.isValid(this, intent)) return
            if (intent.action == toggleAction) {
                // Stays in front until Dart says the toggle is done (toggleDone).
                fireToggle()
            } else {
                val recordingId = intent.getStringExtra("recording_id")
                if (recordingId != null) {
                    channel?.invokeMethod("onOpenRecording", recordingId)
                }
            }
        } else {
            // Tap on the background-work notification (flutter_foreground_task
            // puts its notificationInitialRoute in "route"). Only recording
            // routes and Ask are handled here; "/record" stays with the recorder.
            val route = intent.getStringExtra("route")
            if (route != null && route.startsWith("/transcript/")) {
                val id = route.removePrefix("/transcript/").substringBefore('?')
                if (id.isNotEmpty()) channel?.invokeMethod("onOpenRecording", id)
            } else if (route == askRoute) {
                channel?.invokeMethod("onOpenAsk", null)
            }
        }
    }

    /// "Transcript ready" / "Couldn't transcribe … · Tap to retry": a normal,
    /// dismissable notification on its own channel. Dropped when holo's
    /// notifications are off (permission denied or turned off by the user).
    private fun postJobNotification(id: Int, title: String, text: String, recordingId: String?) {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (!manager.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                jobsChannelId,
                "Transcripts and summaries",
                NotificationManager.IMPORTANCE_DEFAULT,
            )
            channel.description = "Tells you when a transcript or summary is ready, or couldn't finish."
            manager.createNotificationChannel(channel)
        }
        val open = Intent(this, MainActivity::class.java).apply {
            if (recordingId != null) {
                action = openRecordingAction
                putExtra("recording_id", recordingId)
                IntentToken.attach(this@MainActivity, this)
            }
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        var piFlags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) piFlags = piFlags or PendingIntent.FLAG_IMMUTABLE
        val pending = PendingIntent.getActivity(this, id, open, piFlags)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, jobsChannelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_holo)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(pending)
            .setAutoCancel(true)
            .build()
        manager.notify(id, notification)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        if (flutterEngine !== liveEngine) {
            liveEngine = flutterEngine
            liveEngineDartReady = false
            flutterEngine.addEngineLifecycleListener(object : EngineLifecycleListener {
                override fun onPreEngineRestart() {}
                override fun onEngineWillDestroy() {
                    if (liveEngine === flutterEngine) {
                        liveEngine = null
                        liveEngineDartReady = false
                    }
                }
            })
        }
        liveEngineDetached = false
        // Register plugins individually so one failure doesn't kill the rest
        val plugins: List<Pair<String, () -> io.flutter.embedding.engine.plugins.FlutterPlugin>> = listOf(
            "audio_session" to { com.ryanheise.audio_session.AudioSessionPlugin() },
            "connectivity_plus" to { dev.fluttercommunity.plus.connectivity.ConnectivityPlugin() },
            "ffmpeg_kit_flutter_new_audio" to { com.antonkarpenko.ffmpegkit.FFmpegKitFlutterPlugin() },
            "file_picker" to { com.mr.flutter.plugin.filepicker.FilePickerPlugin() },
            "flutter_foreground_task" to { com.pravera.flutter_foreground_task.FlutterForegroundTaskPlugin() },
            "flutter_plugin_android_lifecycle" to { io.flutter.plugins.flutter_plugin_android_lifecycle.FlutterAndroidLifecyclePlugin() },
            "flutter_secure_storage" to { com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin() },
            "home_widget" to { es.antonborri.home_widget.HomeWidgetPlugin() },
            "jni" to { com.github.dart_lang.jni.JniPlugin() },
            "jni_flutter" to { com.github.dart_lang.jni_flutter.JniFlutterPlugin() },
            "just_audio" to { com.ryanheise.just_audio.JustAudioPlugin() },
            "package_info_plus" to { dev.fluttercommunity.plus.packageinfo.PackageInfoPlugin() },
            "permission_handler" to { com.baseflow.permissionhandler.PermissionHandlerPlugin() },
            "record_android" to { com.llfbandit.record.RecordPlugin() },
            "share_plus" to { dev.fluttercommunity.plus.share.SharePlusPlugin() },
            "shared_preferences" to { io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin() },
            "sqlite3_flutter_libs" to { eu.simonbinder.sqlite3_flutter_libs.Sqlite3FlutterLibsPlugin() },
        )
        for ((name, factory) in plugins) {
            try {
                flutterEngine.plugins.add(factory())
            } catch (e: Throwable) {
                Log.e("MainActivity", "Failed to register plugin: $name", e)
            }
        }
        // Phone AI's language model ("holo/local_llm"). The first attach in this
        // process also checks whether the last one crashed during a GPU job.
        LocalLlm.attach(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        // Whether a running recording gets sound ("holo/microphone").
        MicrophoneWatch.attach(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "dartReady" -> {
                    liveEngineDartReady = true
                    deliverPending()
                    result.success(null)
                }
                // Work that must outlive the activity started or ended: see the companion object.
                "setKeepAlive" -> {
                    keepAlive = call.argument<Boolean>("keepAlive") == true
                    restartBlocked = call.argument<Boolean>("restartBlocked") == true
                    result.success(null)
                }
                "postJobNotification" -> {
                    try {
                        postJobNotification(
                            call.argument<Int>("id") ?: 0,
                            call.argument<String>("title") ?: "holo",
                            call.argument<String>("text") ?: "",
                            call.argument<String>("recordingId"),
                        )
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("NOTIFY_FAILED", e.message, null)
                    }
                }
                // App theme id (HoloThemeId.name) -> the matching splash style for the next cold start.
                "setSplashTheme" -> {
                    result.success(applySplashTheme(call.arguments as? String))
                }
                // holo's notification settings (the one-time Transcribe hint's
                // Allow, once Android won't ask again). False: caller falls back.
                "openNotificationSettings" -> {
                    try {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, packageName)
                        } else {
                            Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "sendEmail" -> {
                    // Report an AI reply: a draft in the user's own email app.
                    // ACTION_SENDTO + mailto: only email apps answer it; false
                    // when there is none (Dart then copies the report).
                    val to = call.argument<String>("to") ?: ""
                    val intent = Intent(Intent.ACTION_SENDTO, Uri.parse(call.argument<String>("uri") ?: "mailto:$to"))
                        .putExtra(Intent.EXTRA_EMAIL, arrayOf(to))
                        .putExtra(Intent.EXTRA_SUBJECT, call.argument<String>("subject") ?: "")
                        .putExtra(Intent.EXTRA_TEXT, call.argument<String>("body") ?: "")
                    try {
                        startActivity(intent)
                        result.success(true)
                    } catch (e: ActivityNotFoundException) {
                        result.success(false)
                    }
                }
                "androidVersion" -> result.success("${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})")
                // API level: notification Allow (no prompt before 33) and storage access (asked up to 29).
                "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                "moveToBackground" -> {
                    moveTaskToBack(true)
                    result.success(null)
                }
                // "Restart holo" after a restore: a new process loads the restored database
                // (RestartActivity). The old process and this companion state (liveEngine)
                // die with it. Never while recording or downloading a model (it would
                // die too): false, and Dart falls back to SystemNavigator.pop. A
                // background job alone doesn't stop it: the restart is what loads the
                // restored data, and the job ends as if the process had died.
                "restartApp" -> {
                    if (restartBlocked) {
                        result.success(false)
                    } else {
                        try {
                            RestartActivity.restart(this)
                            result.success(true)
                        } catch (e: Exception) {
                            Log.e("MainActivity", "restartApp failed", e)
                            result.success(false)
                        }
                    }
                }
                // End of a widget toggle: hide (started or stopped) or stay in front (start failed).
                "toggleDone" -> {
                    handler.removeCallbacks(hideFallback)
                    if (call.arguments as? Boolean == true) moveTaskToBack(true)
                    result.success(null)
                }
                // Free/total bytes on the partition holding the app's files
                // (low-storage banner). StatFs needs no permission.
                "getFreeSpace" -> {
                    try {
                        val stat = StatFs(filesDir.absolutePath)
                        result.success(mapOf("free" to stat.availableBytes, "total" to stat.totalBytes))
                    } catch (e: Exception) {
                        result.error("STATFS_FAILED", e.message, null)
                    }
                }
                "pickExportFolder" -> pickExportFolder(call.argument<String>("initialUri"), result)
                "cancelPickCopy" -> {
                    pickCopyCancelled = true
                    result.success(null)
                }
                "pickDocuments" -> pickDocuments(
                    call.argument<String>("type") ?: "*/*",
                    call.argument<List<String>>("mimeTypes"),
                    call.argument<Boolean>("multiple") == true,
                    result,
                )
                "exportFolderName" -> {
                    val uri = call.argument<String>("uri")
                    result.success(if (uri == null) null else exportFolderName(Uri.parse(uri)))
                }
                "writeExportFile" -> writeExportFile(
                    call.argument<String>("uri")!!,
                    call.argument<String>("name")!!,
                    call.argument<ByteArray>("bytes")!!,
                    result,
                )
                else -> result.notImplemented()
            }
        }
    }

    /// Opens the system folder picker in [initialUri] (the last export
    /// folder) or, the first time, in Documents. Android 11+ won't let apps
    /// pick the storage root or Download itself, so Documents is the safe
    /// start. The picked folder's grant is persisted so later saves skip the
    /// picker and its "Allow" prompt.
    private fun pickExportFolder(initialUri: String?, result: MethodChannel.Result) {
        if (pendingFolderResult != null) {
            result.error("BUSY", "The folder picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val start = try {
                    if (initialUri != null) {
                        val tree = Uri.parse(initialUri)
                        DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
                    } else {
                        DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "primary:Documents")
                    }
                } catch (e: Exception) {
                    null
                }
                if (start != null) putExtra(DocumentsContract.EXTRA_INITIAL_URI, start)
            }
        }
        pendingFolderResult = result
        previousExportFolder = initialUri
        try {
            startActivityForResult(intent, pickExportFolderRequest)
        } catch (e: ActivityNotFoundException) {
            pendingFolderResult = null
            result.error("NO_PICKER", "No folder picker on this phone", null)
        }
    }

    /// Opens the system document picker (the same one file_picker showed:
    /// ACTION_OPEN_DOCUMENT, [baseType] narrowed to [mimeTypes]). The picked files
    /// are copied into the cache off the UI thread and returned as
    /// [{path, name, size}]; null when cancelled. Not file_picker: it never
    /// closes the provider's input stream, and Android then kills holo when
    /// that provider's process (android.process.media) dies.
    private fun pickDocuments(baseType: String, mimeTypes: List<String>?, multiple: Boolean, result: MethodChannel.Result) {
        if (pendingDocumentsResult != null) {
            result.error("BUSY", "The file picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            setType(baseType)
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
            if (!mimeTypes.isNullOrEmpty()) putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes.toTypedArray())
        }
        pendingDocumentsResult = result
        try {
            startActivityForResult(intent, pickDocumentsRequest)
        } catch (e: ActivityNotFoundException) {
            pendingDocumentsResult = null
            result.error("NO_PICKER", "No file picker on this phone", null)
        }
    }

    private fun onDocumentsPicked(resultCode: Int, data: Intent?) {
        val result = pendingDocumentsResult ?: return
        pendingDocumentsResult = null
        val uris = mutableListOf<Uri>()
        if (resultCode == android.app.Activity.RESULT_OK && data != null) {
            val clip = data.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
            } else {
                data.data?.let { uris.add(it) }
            }
        }
        if (uris.isEmpty()) {
            result.success(null)
            return
        }
        pickCopyCancelled = false
        val ch = channel
        Thread {
            val dir = File(File(cacheDir, "picked"), System.nanoTime().toString())
            // Sizes the providers report (null when one doesn't): checked
            // against the free space first, and named if the copy fails.
            val sizes = uris.map { pickedSize(it) }
            val needed = if (sizes.all { it != null }) sizes.sumOf { it!! } else null
            var current: String? = null
            // Dart's DocumentPicker shows the copy (bytes so far, Cancel)
            // from here until the result below.
            var copied = 0L
            var shownAt = 0L
            fun report() {
                val bytes = copied
                runOnUiThread { ch?.invokeMethod("onPickProgress", mapOf("copied" to bytes, "total" to needed)) }
            }
            runOnUiThread { ch?.invokeMethod("onPickCopying", mapOf("total" to needed)) }
            try {
                if (needed != null && needed > cacheDir.usableSpace) throw noSpace()
                dir.mkdirs()
                val picked = uris.map { uri ->
                    copyPicked(uri, dir, { current = it }) { n ->
                        copied += n
                        val now = System.currentTimeMillis()
                        if (now - shownAt >= 200) {
                            shownAt = now
                            report()
                        }
                    }
                }
                runOnUiThread { result.success(picked) }
            } catch (e: PickCancelled) {
                dir.deleteRecursively()
                runOnUiThread { result.error("CANCELLED", "The copy was cancelled", null) }
            } catch (e: Exception) {
                dir.deleteRecursively()
                // Dart's DocumentPicker turns these into a toast that says
                // what happened (not enough space: how much it needs and has).
                val details = mapOf("name" to current, "needed" to needed, "free" to cacheDir.usableSpace)
                val code = if (isNoSpace(e)) "NO_SPACE" else "COPY_FAILED"
                runOnUiThread { result.error(code, e.message, details) }
            }
        }.start()
    }

    private fun noSpace() = java.io.IOException("ENOSPC (No space left on device)")

    /// Cancel tapped while a picked file was being copied (cancelPickCopy).
    private class PickCancelled : Exception()

    /// A full disk: ENOSPC from the write, anywhere in the cause chain.
    private fun isNoSpace(e: Throwable): Boolean {
        var t: Throwable? = e
        while (t != null) {
            if (t is android.system.ErrnoException && t.errno == android.system.OsConstants.ENOSPC) return true
            if (t.message?.contains("ENOSPC") == true || t.message?.contains("No space left") == true) return true
            t = t.cause
        }
        return false
    }

    /// The size the provider reports for [uri], or null when it doesn't say.
    private fun pickedSize(uri: Uri): Long? = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
            ?.use { c -> if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else null }
    } catch (e: Exception) {
        null // The copy below finds out what is wrong, or copies it anyway.
    }

    /// Copies [uri] into [dir] under its display name ("name (1).m4a" when two
    /// share one). Both streams are closed by use {}, so no provider
    /// reference outlives the copy. [onBytes] gets each block's size; a
    /// cancel stops at the next block (PickCancelled).
    private fun copyPicked(uri: Uri, dir: File, onName: (String) -> Unit, onBytes: (Int) -> Unit): Map<String, Any> {
        val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
            ?.takeIf { it.isNotBlank() } ?: "file"
        onName(name)
        val safe = name.replace('/', '_').replace('\u0000', '_')
        var out = File(dir, safe)
        var n = 1
        while (out.exists()) {
            val dot = safe.lastIndexOf('.')
            out = File(dir, if (dot > 0) "${safe.substring(0, dot)} ($n)${safe.substring(dot)}" else "$safe ($n)")
            n++
        }
        val input = contentResolver.openInputStream(uri) ?: throw IllegalStateException("Couldn't open $name")
        input.use { from ->
            out.outputStream().use { to ->
                val buf = ByteArray(1 shl 16)
                while (true) {
                    if (pickCopyCancelled) throw PickCancelled()
                    val n = from.read(buf)
                    if (n < 0) break
                    to.write(buf, 0, n)
                    onBytes(n)
                }
            }
        }
        return mapOf("path" to out.absolutePath, "name" to name, "size" to out.length())
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == pickDocumentsRequest) {
            onDocumentsPicked(resultCode, data)
            return
        }
        if (requestCode != pickExportFolderRequest) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingFolderResult ?: return
        pendingFolderResult = null
        val uri = data?.data
        if (resultCode != android.app.Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            contentResolver.takePersistableUriPermission(uri, flags)
            // Drop the old export folder's grant (apps can hold a limited number).
            val previous = previousExportFolder
            if (previous != null && previous != uri.toString()) {
                try {
                    contentResolver.releasePersistableUriPermission(Uri.parse(previous), flags)
                } catch (ignored: Exception) {
                }
            }
            result.success(mapOf("uri" to uri.toString(), "name" to (exportFolderName(uri) ?: "your folder")))
        } catch (e: Exception) {
            result.error("NO_ACCESS", e.message, null)
        }
    }

    /// The tree folder's display name while a persisted write grant exists
    /// and the folder is still there; null otherwise.
    private fun exportFolderName(tree: Uri): String? {
        val granted = contentResolver.persistedUriPermissions.any { it.uri == tree && it.isWritePermission }
        if (!granted) return null
        return try {
            val doc = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
            contentResolver.query(doc, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        } catch (e: Exception) {
            null
        }
    }

    /// Creates [name] in the tree folder and writes [bytes] to it, off the UI
    /// thread. Returns the name Android used ("meeting (1).pdf" when taken).
    private fun writeExportFile(treeUri: String, name: String, bytes: ByteArray, result: MethodChannel.Result) {
        Thread {
            try {
                val tree = Uri.parse(treeUri)
                val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
                val ext = name.substringAfterLast('.', "").lowercase()
                val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
                val doc = DocumentsContract.createDocument(contentResolver, parent, mime, name)
                    ?: throw IllegalStateException("Couldn't create the file")
                contentResolver.openOutputStream(doc)?.use { it.write(bytes) }
                    ?: throw IllegalStateException("Couldn't open the file")
                val saved = contentResolver.query(doc, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) it.getString(0) else null
                } ?: name
                runOnUiThread { result.success(saved) }
            } catch (e: Exception) {
                runOnUiThread { result.error("WRITE_FAILED", e.message, null) }
            }
        }.start()
    }

    private fun fireToggle() {
        val ch = channel
        if (ch == null) {
            pendingToggle = true
            return
        }
        handler.removeCallbacks(hideFallback)
        handler.postDelayed(hideFallback, toggleHideTimeoutMs)
        runOnUiThread { ch.invokeMethod("onHotkeyToggle", null) }
    }

    override fun onDestroy() {
        handler.removeCallbacks(hideFallback)
        super.onDestroy()
    }
}
