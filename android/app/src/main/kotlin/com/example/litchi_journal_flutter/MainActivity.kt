package com.example.litchi_journal_flutter

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL =
            "com.example.litchi_journal_flutter/focus_timer_notification"
        private const val REQ_POST_NOTIFICATIONS = 4012
    }

    private var notificationChannel: MethodChannel? = null
    private var askedNotificationPermissionThisRun = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleFocusIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleFocusIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        FocusTimerNotificationManager.repostLastIfAny(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        notificationChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    @Suppress("UNCHECKED_CAST")
                    val args = call.arguments as? Map<String, Any?> ?: emptyMap()
                    FocusTimerNotificationManager.show(this, args)
                    maybeRequestNotificationPermission()
                    result.success(null)
                }

                "cancel" -> {
                    FocusTimerNotificationManager.cancel(this)
                    result.success(null)
                }

                "consumePendingAction" -> {
                    // 等 Dart 注册完 handler 后再绑定直发器，避免冷启动 Intent 被丢弃。
                    FocusTimerNotificationManager.setActionDispatcher { action ->
                        runOnUiThread {
                            channel.invokeMethod("onAction", action)
                        }
                    }
                    result.success(FocusTimerNotificationManager.consumePendingAction())
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        FocusTimerNotificationManager.setActionDispatcher(null)
        notificationChannel?.setMethodCallHandler(null)
        notificationChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_POST_NOTIFICATIONS &&
            grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        ) {
            FocusTimerNotificationManager.repostLastIfAny(this)
        }
    }

    private fun maybeRequestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (askedNotificationPermissionThisRun) return
        if (FocusTimerNotificationManager.hasNotificationPermission(this)) return
        askedNotificationPermissionThisRun = true
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQ_POST_NOTIFICATIONS,
        )
    }

    private fun handleFocusIntent(intent: Intent?) {
        val action = intent?.getStringExtra(FocusTimerNotificationManager.EXTRA_FOCUS_ACTION)
            ?: return
        intent.removeExtra(FocusTimerNotificationManager.EXTRA_FOCUS_ACTION)
        FocusTimerNotificationManager.dispatchOrQueueAction(action)
    }
}
