package com.example.music_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.view.KeyEvent
import android.widget.RemoteViews
import java.io.File
import kotlin.math.PI
import kotlin.math.sin

class QubeWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        val keyCode = when (intent.action) {
            ACTION_PREV -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
            ACTION_REWIND -> KeyEvent.KEYCODE_MEDIA_REWIND
            ACTION_PLAY_PAUSE -> KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
            ACTION_FORWARD -> KeyEvent.KEYCODE_MEDIA_FAST_FORWARD
            ACTION_NEXT -> KeyEvent.KEYCODE_MEDIA_NEXT
            else -> return
        }
        val downIntent = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
            setClassName(context, "com.ryanheise.audioservice.MediaButtonReceiver")
            putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
        }
        context.sendBroadcast(downIntent)
        val upIntent = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
            setClassName(context, "com.ryanheise.audioservice.MediaButtonReceiver")
            putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_UP, keyCode))
        }
        context.sendBroadcast(upIntent)
    }

    companion object {
        private const val PREFS_NAME = "QubeWidgetPrefs"
        private const val ACTION_PREV = "com.example.music_app.WIDGET_PREV"
        private const val ACTION_REWIND = "com.example.music_app.WIDGET_REWIND"
        private const val ACTION_PLAY_PAUSE = "com.example.music_app.WIDGET_PLAY_PAUSE"
        private const val ACTION_FORWARD = "com.example.music_app.WIDGET_FORWARD"
        private const val ACTION_NEXT = "com.example.music_app.WIDGET_NEXT"

        fun updateFromFlutter(
            context: Context,
            title: String,
            artist: String,
            isPlaying: Boolean,
            positionMs: Long,
            durationMs: Long,
            coverPath: String?,
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putString("title", title)
                .putString("artist", artist)
                .putBoolean("isPlaying", isPlaying)
                .putLong("positionMs", positionMs)
                .putLong("durationMs", durationMs)
                .putString("coverPath", coverPath)
                .apply()

            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, QubeWidgetProvider::class.java),
            )
            for (id in ids) {
                updateWidget(context, manager, id)
            }
        }

        private fun updateWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int,
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val title = prefs.getString("title", "Not Playing") ?: "Not Playing"
            val artist = prefs.getString("artist", "Tap to open Qube") ?: "Tap to open Qube"
            val isPlaying = prefs.getBoolean("isPlaying", false)
            val positionMs = prefs.getLong("positionMs", 0L)
            val durationMs = prefs.getLong("durationMs", 0L)
            val coverPath = prefs.getString("coverPath", null)

            val views = RemoteViews(context.packageName, R.layout.qube_app_widget)
            views.setTextViewText(R.id.widget_title, title)
            views.setTextViewText(R.id.widget_artist, artist)
            views.setImageViewResource(
                R.id.widget_play_pause,
                if (isPlaying) R.drawable.ic_widget_pause else R.drawable.ic_widget_play,
            )

            val progress = if (durationMs > 0L) {
                (positionMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
            } else {
                0f
            }
            val waveBitmap = drawWavySeekBitmap(
                progress = progress,
                isPlaying = isPlaying,
                phase = (positionMs / 250.0).toFloat(),
            )
            views.setImageViewBitmap(R.id.widget_wave_seek, waveBitmap)
            views.setTextViewText(
                R.id.widget_time,
                "${formatMs(positionMs)} / ${formatMs(durationMs)}",
            )

            var coverSet = false
            if (!coverPath.isNullOrEmpty()) {
                val file = File(coverPath)
                if (file.exists()) {
                    try {
                        val options = BitmapFactory.Options().apply { inSampleSize = 2 }
                        val bitmap = BitmapFactory.decodeFile(file.absolutePath, options)
                        if (bitmap != null) {
                            views.setImageViewBitmap(R.id.widget_cover, bitmap)
                            coverSet = true
                        }
                    } catch (_: Exception) {
                        // Fall back to launcher icon below.
                    }
                }
            }
            if (!coverSet) {
                views.setImageViewResource(R.id.widget_cover, R.mipmap.ic_launcher)
            }

            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val openPending = PendingIntent.getActivity(
                context,
                0,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_root, openPending)
            views.setOnClickPendingIntent(R.id.widget_prev, actionPending(context, ACTION_PREV, 1))
            views.setOnClickPendingIntent(
                R.id.widget_rewind,
                actionPending(context, ACTION_REWIND, 2),
            )
            views.setOnClickPendingIntent(
                R.id.widget_play_pause,
                actionPending(context, ACTION_PLAY_PAUSE, 3),
            )
            views.setOnClickPendingIntent(
                R.id.widget_forward,
                actionPending(context, ACTION_FORWARD, 4),
            )
            views.setOnClickPendingIntent(R.id.widget_next, actionPending(context, ACTION_NEXT, 5))

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }

        private fun drawWavySeekBitmap(
            progress: Float,
            isPlaying: Boolean,
            phase: Float,
        ): Bitmap {
            val width = 600
            val height = 44
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)

            val padX = 12f
            val trackWidth = width - padX * 2f
            val centerY = height / 2f
            val activeX = padX + trackWidth * progress.coerceIn(0f, 1f)

            val inactivePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.argb(65, 255, 255, 255)
                strokeWidth = 5f
                style = Paint.Style.STROKE
                strokeCap = Paint.Cap.ROUND
            }
            canvas.drawLine(activeX, centerY, padX + trackWidth, centerY, inactivePaint)

            val activePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.parseColor("#1DB954")
                strokeWidth = 6f
                style = Paint.Style.STROKE
                strokeCap = Paint.Cap.ROUND
                strokeJoin = Paint.Join.ROUND
            }

            val amplitude = if (isPlaying) 7.5f else 2.5f
            val wavelength = 34f
            val wavePath = Path()
            var x = padX
            var first = true
            while (x <= activeX) {
                val y = centerY +
                    sin(((x - padX) / wavelength) * (2f * PI.toFloat()) + phase) * amplitude
                if (first) {
                    wavePath.moveTo(x, y)
                    first = false
                } else {
                    wavePath.lineTo(x, y)
                }
                x += 3f
            }
            if (!first) {
                canvas.drawPath(wavePath, activePaint)
            }

            val thumbPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE
                style = Paint.Style.FILL
            }
            canvas.drawCircle(activeX, centerY, 8.5f, thumbPaint)

            return bitmap
        }

        private fun actionPending(
            context: Context,
            action: String,
            requestCode: Int,
        ): PendingIntent {
            val intent = Intent(context, QubeWidgetProvider::class.java).apply {
                this.action = action
            }
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun formatMs(ms: Long): String {
            if (ms <= 0L) return "0:00"
            val totalSeconds = ms / 1000L
            val minutes = totalSeconds / 60L
            val seconds = totalSeconds % 60L
            return "$minutes:${seconds.toString().padStart(2, '0')}"
        }
    }
}
