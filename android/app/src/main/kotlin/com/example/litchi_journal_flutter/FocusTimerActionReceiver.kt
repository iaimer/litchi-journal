package com.example.litchi_journal_flutter

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class FocusTimerActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != FocusTimerNotificationManager.ACTION_TOGGLE_PAUSE) return
        // 不在 BroadcastReceiver 内启动 Activity（Android 12+ 禁止通知跳板），仅向存活引擎分发。
        FocusTimerNotificationManager.dispatchOrQueueAction(
            FocusTimerNotificationManager.FLUTTER_ACTION_TOGGLE_PAUSE,
        )
    }
}
