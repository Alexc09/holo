package com.holo.assistant

import android.content.Context
import android.content.Intent
import android.util.Base64
import java.security.MessageDigest
import java.security.SecureRandom

/// Per-install secret that proves a HOTKEY_TOGGLE / OPEN_RECORDING intent came
/// from holo's own widgets or notifications. MainActivity is exported (it's the
/// launcher), so any app can send it an explicit intent with those actions;
/// only intents carrying this token are acted on. The token travels inside
/// holo's PendingIntents, which other apps can't read.
object IntentToken {
    private const val PREFS = "holo_intent_token"
    private const val KEY = "token"
    const val EXTRA = "com.holo.assistant.INTENT_TOKEN"

    @Volatile private var cached: String? = null

    @Synchronized
    fun get(context: Context): String {
        cached?.let { return it }
        val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val token = prefs.getString(KEY, null) ?: ByteArray(32).let { bytes ->
            SecureRandom().nextBytes(bytes)
            Base64.encodeToString(bytes, Base64.NO_WRAP).also { prefs.edit().putString(KEY, it).commit() }
        }
        cached = token
        return token
    }

    fun attach(context: Context, intent: Intent): Intent = intent.putExtra(EXTRA, get(context))

    fun isValid(context: Context, intent: Intent): Boolean {
        // A foreign intent can carry extras that fail to unparcel; that's just "not ours".
        val sent = try { intent.getStringExtra(EXTRA) } catch (e: Exception) { null } ?: return false
        return MessageDigest.isEqual(sent.toByteArray(Charsets.UTF_8), get(context).toByteArray(Charsets.UTF_8))
    }
}
