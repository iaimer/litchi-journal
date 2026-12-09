package com.example.litchi_journal_flutter

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews
import java.util.Locale

object FocusTimerNotificationManager {
    const val CHANNEL_ID = "focus_timer_live"
    const val NOTIFICATION_ID = 10086
    const val EXTRA_FOCUS_ACTION = "focus_timer_action"
    const val ACTION_TOGGLE_PAUSE = "com.example.litchi_journal_flutter.ACTION_TOGGLE_PAUSE"

    const val FLUTTER_ACTION_TOGGLE_PAUSE = "toggle_pause"
    const val FLUTTER_ACTION_OPEN_TIMER = "open_timer"
    const val FLUTTER_ACTION_OPEN_FINISH = "open_finish"

    private var lastPayload: Map<String, Any?>? = null
    private var lastChronometerBaseElapsedMs: Long? = null
    private var actionDispatcher: ((String) -> Unit)? = null
    private var pendingAction: String? = null

    fun setActionDispatcher(dispatcher: ((String) -> Unit)?) {
        actionDispatcher = dispatcher
    }

    fun dispatchOrQueueAction(action: String): Boolean {
        val dispatcher = actionDispatcher
        if (dispatcher != null) {
            dispatcher(action)
            return true
        }
        pendingAction = action
        return false
    }

    fun consumePendingAction(): String? {
        val action = pendingAction
        pendingAction = null
        return action
    }

    fun hasNotificationPermission(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    fun show(
        context: Context,
        payload: Map<String, Any?>,
        chronometerBaseOverride: Long? = null,
    ) {
        lastPayload = payload
        val isRunning = payload["isRunning"] as? Boolean ?: false
        val elapsedSeconds = ((payload["elapsedSeconds"] as? Number)?.toInt() ?: 0)
            .coerceAtLeast(0)
        val hasPendingSave = payload["hasPendingSave"] as? Boolean ?: false
        val runningBase = if (isRunning && !hasPendingSave) {
            chronometerBaseOverride ?: (SystemClock.elapsedRealtime() - elapsedSeconds * 1000L)
        } else {
            null
        }
        lastChronometerBaseElapsedMs = runningBase

        if (!hasNotificationPermission(context)) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        ensureChannel(manager)

        val habitKey = (payload["habitKey"] as? String)?.trim().orEmpty()
        val displayName =
            (payload["displayName"] as? String)?.trim().orEmpty().ifEmpty { "专注计时" }
        val colorArgb = (payload["colorArgb"] as? Number)?.toInt() ?: 0
        val habitIconRes = habitIconResFor(habitKey)
        val effectiveElapsedMs = if (runningBase != null) {
            (SystemClock.elapsedRealtime() - runningBase).coerceAtLeast(0L)
        } else {
            elapsedSeconds * 1000L
        }

        val openTimerPending = createActivityPendingIntent(
            context,
            requestCode = 101,
            action = FLUTTER_ACTION_OPEN_TIMER,
        )
        val openFinishPending = createActivityPendingIntent(
            context,
            requestCode = 102,
            action = FLUTTER_ACTION_OPEN_FINISH,
        )
        val togglePending = PendingIntent.getBroadcast(
            context,
            103,
            Intent(context, FocusTimerActionReceiver::class.java).apply {
                action = ACTION_TOGGLE_PAUSE
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = if (canPostLiveUpdate(manager)) {
            buildLiveUpdateNotification(
                context = context,
                habitIconRes = habitIconRes,
                displayName = displayName,
                colorArgb = colorArgb,
                isRunning = isRunning,
                effectiveElapsedMs = effectiveElapsedMs,
                hasPendingSave = hasPendingSave,
                openTimerPending = openTimerPending,
                openFinishPending = openFinishPending,
                togglePending = togglePending,
            )
        } else {
            buildLegacyCustomNotification(
                context = context,
                habitIconRes = habitIconRes,
                displayName = displayName,
                isRunning = isRunning,
                elapsedSeconds = elapsedSeconds,
                hasPendingSave = hasPendingSave,
                runningBase = runningBase,
                openTimerPending = openTimerPending,
                openFinishPending = openFinishPending,
                togglePending = togglePending,
            )
        }

        manager.notify(NOTIFICATION_ID, notification)
    }

    private fun canPostLiveUpdate(manager: NotificationManager): Boolean {
        if (Build.VERSION.SDK_INT < 36) return false
        return try {
            manager.canPostPromotedNotifications()
        } catch (_: Throwable) {
            false
        }
    }

    private fun buildLiveUpdateNotification(
        context: Context,
        habitIconRes: Int,
        displayName: String,
        colorArgb: Int,
        isRunning: Boolean,
        effectiveElapsedMs: Long,
        hasPendingSave: Boolean,
        openTimerPending: PendingIntent,
        openFinishPending: PendingIntent,
        togglePending: PendingIntent,
    ): Notification {
        val formatted = formatElapsed((effectiveElapsedMs / 1000L).toInt())
        val statusText = when {
            hasPendingSave -> "待保存 · $formatted"
            isRunning -> "专注中"
            else -> "已暂停 · $formatted"
        }
        val builder = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(habitIconRes)
            .setContentTitle(displayName)
            .setContentText(statusText)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_STOPWATCH)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(openTimerPending)
            .addExtras(Bundle().apply { putBoolean("android.requestPromotedOngoing", true) })
            .apply {
                if (colorArgb != 0) setColor(colorArgb)
            }

        if (Build.VERSION.SDK_INT >= 36) {
            builder.setFlag(Notification.FLAG_PROMOTED_ONGOING, true)
            if (isRunning && !hasPendingSave) {
                val wallBase = System.currentTimeMillis() - effectiveElapsedMs
                builder
                    .setShowWhen(true)
                    .setWhen(wallBase)
                    .setUsesChronometer(true)
                    .setChronometerCountDown(false)
            } else {
                builder
                    .setShowWhen(false)
                    .setUsesChronometer(false)
                    .setShortCriticalText(formatted)
            }
        }

        if (!hasPendingSave) {
            val toggleIcon = if (isRunning) {
                R.drawable.ic_focus_live_pause
            } else {
                R.drawable.ic_focus_live_play
            }
            val toggleTitle = if (isRunning) "暂停" else "继续"
            builder.addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(context, toggleIcon),
                    toggleTitle,
                    togglePending,
                ).build(),
            )
            builder.addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(context, R.drawable.ic_focus_live_stop),
                    "停止",
                    openFinishPending,
                ).build(),
            )
        }
        return builder.build()
    }

    private fun buildLegacyCustomNotification(
        context: Context,
        habitIconRes: Int,
        displayName: String,
        isRunning: Boolean,
        elapsedSeconds: Int,
        hasPendingSave: Boolean,
        runningBase: Long?,
        openTimerPending: PendingIntent,
        openFinishPending: PendingIntent,
        togglePending: PendingIntent,
    ): Notification {
        val subtitle = when {
            hasPendingSave -> "$displayName · 待保存"
            isRunning -> "$displayName · 专注中"
            else -> "$displayName · 已暂停"
        }
        val views = RemoteViews(context.packageName, R.layout.notification_focus_timer).apply {
            setTextViewText(R.id.focus_subtitle, subtitle)

            if (runningBase != null) {
                setViewVisibility(R.id.focus_chronometer, View.VISIBLE)
                setViewVisibility(R.id.focus_elapsed_text, View.GONE)
                setChronometer(R.id.focus_chronometer, runningBase, null, true)
            } else {
                setChronometer(
                    R.id.focus_chronometer,
                    SystemClock.elapsedRealtime(),
                    null,
                    false,
                )
                setViewVisibility(R.id.focus_chronometer, View.GONE)
                setViewVisibility(R.id.focus_elapsed_text, View.VISIBLE)
                setTextViewText(R.id.focus_elapsed_text, formatElapsed(elapsedSeconds))
            }

            if (hasPendingSave) {
                setViewVisibility(R.id.focus_btn_toggle, View.GONE)
            } else {
                setViewVisibility(R.id.focus_btn_toggle, View.VISIBLE)
                setImageViewResource(
                    R.id.focus_btn_toggle,
                    if (isRunning) R.drawable.ic_focus_notif_pause else R.drawable.ic_focus_notif_play,
                )
                setContentDescription(
                    R.id.focus_btn_toggle,
                    if (isRunning) "暂停专注" else "继续专注",
                )
                setOnClickPendingIntent(R.id.focus_btn_toggle, togglePending)
            }

            setOnClickPendingIntent(R.id.focus_btn_finish, openFinishPending)
        }

        return Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(habitIconRes)
            .setContentTitle(subtitle)
            .setContentText(formatElapsed(elapsedSeconds))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_STOPWATCH)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(openTimerPending)
            .setStyle(Notification.DecoratedCustomViewStyle())
            .setCustomContentView(views)
            .setCustomBigContentView(views)
            .build()
    }

    fun repostLastIfAny(context: Context) {
        val payload = lastPayload ?: return
        show(context, payload, chronometerBaseOverride = lastChronometerBaseElapsedMs)
    }

    fun cancel(context: Context) {
        lastPayload = null
        lastChronometerBaseElapsedMs = null
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.cancel(NOTIFICATION_ID)
    }

    private fun ensureChannel(manager: NotificationManager) {
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "专注计时",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "显示正在进行的专注计时与快捷控制"
            setSound(null, null)
            enableVibration(false)
            enableLights(false)
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        manager.createNotificationChannel(channel)
    }

    private fun createActivityPendingIntent(
        context: Context,
        requestCode: Int,
        action: String,
    ): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_FOCUS_ACTION, action)
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun habitIconResFor(habitKey: String): Int = when (habitKey) {
        "reading" -> R.drawable.ic_stat_habit_reading
        "language" -> R.drawable.ic_stat_habit_language
        else -> R.drawable.ic_stat_focus_timer
    }

    private fun formatElapsed(totalSeconds: Int): String {
        val safe = totalSeconds.coerceAtLeast(0)
        val hours = safe / 3600
        val minutes = (safe % 3600) / 60
        val seconds = safe % 60
        return if (hours > 0) {
            String.format(Locale.ROOT, "%02d:%02d:%02d", hours, minutes, seconds)
        } else {
            String.format(Locale.ROOT, "%02d:%02d", minutes, seconds)
        }
    }
}
