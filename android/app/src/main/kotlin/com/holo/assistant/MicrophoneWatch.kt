package com.holo.assistant

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.AudioRecordingConfiguration
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Tells Dart (microphone_watch.dart, "holo/microphone") when Android gives
/// the running recording silence instead of sound, and when the sound is back.
///
/// - An answered phone call always counts, read from the audio mode: not every
///   phone reports the recorder as silenced then.
/// - Android 10 and later also say it themselves (isClientSilenced): another
///   app that takes the microphone, the microphone switched off in Quick
///   Settings. A recorder that is paused but not stopped is still listed, so
///   the end is seen too.
/// - Before Android 10 there is no such signal: an internet call counts too.
///
/// It also holds the audio focus while recording, so music stops when a
/// recording starts. Losing the focus later means nothing here: an app that
/// only plays sound doesn't take the microphone.
///
/// Everything runs on the main thread.
object MicrophoneWatch {
    private const val TAG = "MicrophoneWatch"
    private const val CHANNEL = "holo/microphone"

    /// How often the audio mode is read while recording.
    private const val MODE_CHECK_MS = 1000L

    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var audio: AudioManager? = null
    private var watching = false
    private var isSilenced = false
    private var isInCall = false
    private var lost = false
    private var focus: AudioFocusRequest? = null

    /// The recorder's audio session, null until Android lists it. The record
    /// plugin doesn't tell it and other apps' recorders are listed without a
    /// name: it is the first one that wasn't there when Dart was about to
    /// start the recorder ([sessionsBefore]).
    private var session: Int? = null
    private var sessionsBefore = emptySet<Int>()

    private val recorders = object : AudioManager.AudioRecordingCallback() {
        override fun onRecordingConfigChanged(configs: List<AudioRecordingConfiguration>) {
            if (Build.VERSION.SDK_INT < 29) return
            isSilenced = readSilenced(configs) ?: return
            tell()
        }
    }

    private val modeCheck = object : Runnable {
        override fun run() {
            val mode = audio?.mode
            isInCall = mode == AudioManager.MODE_IN_CALL ||
                (Build.VERSION.SDK_INT < 29 && mode == AudioManager.MODE_IN_COMMUNICATION)
            tell()
            main.postDelayed(this, MODE_CHECK_MS)
        }
    }

    fun attach(context: Context, messenger: BinaryMessenger) {
        audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        channel = MethodChannel(messenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "start" -> start()
                        "newRecorder" -> expectRecorder()
                        "stop" -> stop()
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    result.success(null)
                } catch (e: RuntimeException) {
                    Log.w(TAG, "${call.method} failed", e)
                    result.error("microphone_watch", e.message, null)
                }
            }
        }
    }

    /// A recording is about to start.
    private fun start() {
        stop()
        watching = true
        expectRecorder()
        if (Build.VERSION.SDK_INT >= 29) audio?.registerAudioRecordingCallback(recorders, main)
        main.post(modeCheck)
        requestFocus()
    }

    /// The recording's next recorder is about to start (its next piece).
    private fun expectRecorder() {
        session = null
        sessionsBefore = audio?.activeRecordingConfigurations.orEmpty().map { it.clientAudioSessionId }.toSet()
    }

    private fun stop() {
        if (!watching) return
        watching = false
        isSilenced = false
        isInCall = false
        lost = false
        session = null
        if (Build.VERSION.SDK_INT >= 29) audio?.unregisterAudioRecordingCallback(recorders)
        main.removeCallbacks(modeCheck)
        abandonFocus()
    }

    /// Null while the recorder isn't listed (between two pieces): then the
    /// last answer stands.
    @RequiresApi(29)
    private fun readSilenced(configs: List<AudioRecordingConfiguration>): Boolean? {
        val id = session
            ?: configs.firstOrNull { it.clientAudioSessionId !in sessionsBefore }?.clientAudioSessionId
            ?: return null
        session = id
        return configs.firstOrNull { it.clientAudioSessionId == id }?.isClientSilenced
    }

    private fun tell() {
        val isLost = isSilenced || isInCall
        if (!watching || isLost == lost) return
        lost = isLost
        channel?.invokeMethod("soundLost", isLost)
    }

    @Suppress("DEPRECATION")
    private fun requestFocus() {
        if (Build.VERSION.SDK_INT >= 26) {
            val attributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN).setAudioAttributes(attributes).build()
            focus = request
            audio?.requestAudioFocus(request)
        } else {
            audio?.requestAudioFocus(null, AudioManager.STREAM_VOICE_CALL, AudioManager.AUDIOFOCUS_GAIN)
        }
    }

    @Suppress("DEPRECATION")
    private fun abandonFocus() {
        if (Build.VERSION.SDK_INT >= 26) {
            focus?.let { audio?.abandonAudioFocusRequest(it) }
            focus = null
        } else {
            audio?.abandonAudioFocus(null)
        }
    }
}
