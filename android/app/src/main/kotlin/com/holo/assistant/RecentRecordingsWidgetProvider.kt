package com.holo.assistant

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray

class RecentRecordingsWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == "com.holo.assistant.WIDGET_REFRESH") {
            val appWidgetManager = AppWidgetManager.getInstance(context)
            val ids = intent.getIntArrayExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS)
            if (ids != null) {
                onUpdate(context, appWidgetManager, ids)
            }
        }
    }

    companion object {
        private data class ItemIds(val container: Int, val title: Int, val duration: Int, val date: Int)

        private val items = arrayOf(
            ItemIds(R.id.widget_item_0, R.id.item_title_0, R.id.item_duration_0, R.id.item_date_0),
            ItemIds(R.id.widget_item_1, R.id.item_title_1, R.id.item_duration_1, R.id.item_date_1),
            ItemIds(R.id.widget_item_2, R.id.item_title_2, R.id.item_duration_2, R.id.item_date_2),
            ItemIds(R.id.widget_item_3, R.id.item_title_3, R.id.item_duration_3, R.id.item_date_3),
            ItemIds(R.id.widget_item_4, R.id.item_title_4, R.id.item_duration_4, R.id.item_date_4),
        )

        fun updateWidget(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int) {
            val prefs = context.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
            val json = prefs.getString("widget_recent_recordings", null)
            val isRecording = prefs.getBoolean("widget_is_recording", false)

            val views = RemoteViews(context.packageName, R.layout.widget_recent_recordings)

            val headerIconRes = if (isRecording) R.drawable.ic_widget_stop else R.drawable.ic_widget_mic
            views.setImageViewResource(R.id.widget_header_record_btn, headerIconRes)

            val recordIntent = Intent(context, MainActivity::class.java).apply {
                action = "com.holo.assistant.HOTKEY_TOGGLE"
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                IntentToken.attach(context, this)
            }
            val recordPendingIntent = PendingIntent.getActivity(
                context, 100, recordIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_header_record_btn, recordPendingIntent)

            val recordings = if (json != null) {
                try { JSONArray(json) } catch (_: Exception) { JSONArray() }
            } else {
                JSONArray()
            }

            for (i in 0 until 5) {
                val slot = items[i]
                if (i < recordings.length()) {
                    val item = recordings.getJSONObject(i)
                    val title = item.optString("title", "Untitled")
                    val durationMs = item.optLong("durationMs", 0)
                    val createdAt = item.optString("createdAt", "")
                    val id = item.optString("id", "")

                    views.setViewVisibility(slot.container, View.VISIBLE)
                    views.setTextViewText(slot.title, title)
                    views.setTextViewText(slot.duration, formatDuration(durationMs))
                    views.setTextViewText(slot.date, formatDate(createdAt))

                    val openIntent = Intent(context, MainActivity::class.java).apply {
                        action = "com.holo.assistant.OPEN_RECORDING"
                        putExtra("recording_id", id)
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                        IntentToken.attach(context, this)
                    }
                    val openPendingIntent = PendingIntent.getActivity(
                        context, 200 + i, openIntent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                    views.setOnClickPendingIntent(slot.container, openPendingIntent)
                } else {
                    views.setViewVisibility(slot.container, View.GONE)
                }
            }

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }

        private fun formatDuration(ms: Long): String {
            val totalSeconds = ms / 1000
            val minutes = totalSeconds / 60
            val seconds = totalSeconds % 60
            return if (minutes > 0) "${minutes}m ${seconds}s" else "${seconds}s"
        }

        private fun formatDate(isoDate: String): String {
            if (isoDate.isEmpty()) return ""
            return try {
                val parts = isoDate.split("T")[0].split("-")
                if (parts.size == 3) "${parts[1]}/${parts[2]}" else isoDate.take(10)
            } catch (_: Exception) {
                isoDate.take(10)
            }
        }
    }
}
