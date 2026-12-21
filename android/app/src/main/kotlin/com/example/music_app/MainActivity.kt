package com.example.music_app

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestNotificationPermissionIfNeeded()
    }

    override fun onResume() {
        super.onResume()
        ReengagementReceiver.scheduleReset(applicationContext)
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1001)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.qube.music/widget",
        ).setMethodCallHandler { call, result ->
            if (call.method == "updateWidget") {
                val title = call.argument<String>("title") ?: "Not Playing"
                val artist = call.argument<String>("artist") ?: "Tap to open Qube"
                val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                val positionMs = (call.argument<Number>("positionMs") ?: 0).toLong()
                val durationMs = (call.argument<Number>("durationMs") ?: 0).toLong()
                val coverPath = call.argument<String>("coverPath")
                QubeWidgetProvider.updateFromFlutter(
                    context = applicationContext,
                    title = title,
                    artist = artist,
                    isPlaying = isPlaying,
                    positionMs = positionMs,
                    durationMs = durationMs,
                    coverPath = coverPath,
                )
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }
}
