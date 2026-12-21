package com.example.music_app

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build

class ReengagementReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED -> restoreSchedule(context)
            ACTION_REMINDER -> {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                val step = prefs.getInt(KEY_STEP, 0).coerceIn(0, MESSAGES.lastIndex)
                showHeadsUpNotification(context, step)
                val nextStep = (step + 1) % MESSAGES.size
                scheduleStep(context, nextStep, DELAYS_MS[nextStep])
            }
        }
    }

    companion object {
        private const val PREFS_NAME = "QubeReengagementPrefs"
        private const val KEY_STEP = "step"
        private const val KEY_TRIGGER_AT = "trigger_at_ms"
        private const val CHANNEL_ID = "qube_new_music_reminders"
        private const val NOTIFICATION_ID = 4041
        const val ACTION_REMINDER = "com.example.music_app.REENGAGEMENT_REMINDER"

        private const val HOUR_MS = 60L * 60L * 1000L
        private const val DAY_MS = 24L * HOUR_MS

        // Loop delays: 24 hours -> 2 days -> 5 days -> 7 days (1 week) -> repeats
        private val DELAYS_MS = longArrayOf(
            24L * HOUR_MS,
            2L * DAY_MS,
            5L * DAY_MS,
            7L * DAY_MS,
        )

        private val MESSAGES = arrayOf(
            "Don't miss out on new songs" to
                "Fresh tracks & your favorites are waiting on Qube. Tap to listen!",
            "New trending hits are out" to
                "Catch the latest drops before everyone else — jump back into Qube.",
            "Your playlists miss you" to
                "Pick up where you left off and discover new tracks tailored for you.",
            "Weekly music drop is ready" to
                "A whole week of fresh songs and recommendations is waiting on Qube!",
        )

        fun scheduleReset(context: Context) {
            scheduleStep(context, step = 0, delayMs = DELAYS_MS[0])
        }

        private fun restoreSchedule(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val step = prefs.getInt(KEY_STEP, 0).coerceIn(0, MESSAGES.lastIndex)
            val triggerAt = prefs.getLong(KEY_TRIGGER_AT, 0L)
            val remaining = triggerAt - System.currentTimeMillis()
            val delayMs = if (remaining > 60_000L) remaining else DELAYS_MS[step]
            scheduleStep(context, step, delayMs)
        }

        private fun scheduleStep(context: Context, step: Int, delayMs: Long) {
            val triggerAt = System.currentTimeMillis() + delayMs
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putInt(KEY_STEP, step)
                .putLong(KEY_TRIGGER_AT, triggerAt)
                .apply()

            val alarmManager =
                context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val intent = Intent(context, ReengagementReceiver::class.java).apply {
                action = ACTION_REMINDER
            }
            val pending = PendingIntent.getBroadcast(
                context,
                NOTIFICATION_ID,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            alarmManager.setAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                triggerAt,
                pending,
            )
        }

        private fun showHeadsUpNotification(context: Context, step: Int) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
            ) {
                return
            }

            val manager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    ?: return

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "New Music Reminders",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "Reminders for new songs and playlists on Qube"
                    enableVibration(true)
                }
                manager.createNotificationChannel(channel)
            }

            val (title, body) = MESSAGES[step.coerceIn(0, MESSAGES.lastIndex)]
            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openPending = PendingIntent.getActivity(
                context,
                NOTIFICATION_ID,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }

            val notification = builder
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true)
                .setContentIntent(openPending)
                .build()

            manager.notify(NOTIFICATION_ID, notification)
        }
    }
}
