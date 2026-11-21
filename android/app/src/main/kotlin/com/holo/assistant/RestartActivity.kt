package com.holo.assistant

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Process

/// Restarts holo (after a backup restore, so every provider opens the restored database).
/// The ProcessPhoenix pattern: this invisible activity runs in its own ":restart" process
/// (manifest). It kills holo's main process, starts the launcher intent in a fresh task,
/// then ends its own process. It is started while holo is in front, and it is the top
/// activity when it starts holo again, so Android's background-start rules allow both.
/// Not exported: no other app can start it.
class RestartActivity : Activity() {

    companion object {
        private const val EXTRA_LAUNCH = "com.holo.assistant.RESTART_LAUNCH"
        private const val EXTRA_MAIN_PID = "com.holo.assistant.RESTART_MAIN_PID"

        /// Called in the main process; throws when holo has no launcher intent.
        fun restart(context: Context) {
            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: throw IllegalStateException("No launch intent")
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            context.startActivity(
                Intent(context, RestartActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    .putExtra(EXTRA_LAUNCH, launch)
                    .putExtra(EXTRA_MAIN_PID, Process.myPid()),
            )
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val pid = intent.getIntExtra(EXTRA_MAIN_PID, -1)
        if (pid > 0 && pid != Process.myPid()) Process.killProcess(pid)
        val launch = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(EXTRA_LAUNCH, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(EXTRA_LAUNCH)
        }
        if (launch != null) startActivity(launch)
        finish()
        Runtime.getRuntime().exit(0)
    }
}
