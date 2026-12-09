import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/focus_timer.dart';

typedef FocusTimerNotificationActionHandler =
    Future<void> Function(String action);

/// 专注计时常驻通知桥接接口（Android 通知栏大字计时卡片 + 圆形快捷按钮）。
abstract class FocusTimerNotificationBridge {
  Future<void> sync(
    FocusTimerSession? session, {
    required int elapsedSeconds,
    required DateTime now,
  });

  void setActionHandler(FocusTimerNotificationActionHandler? handler);

  void dispose();
}

class NoopFocusTimerNotificationBridge implements FocusTimerNotificationBridge {
  @override
  Future<void> sync(
    FocusTimerSession? session, {
    required int elapsedSeconds,
    required DateTime now,
  }) async {}

  @override
  void setActionHandler(FocusTimerNotificationActionHandler? handler) {}

  @override
  void dispose() {}
}

class MethodChannelFocusTimerNotificationBridge
    implements FocusTimerNotificationBridge {
  static const MethodChannel _channel = MethodChannel(
    'com.example.litchi_journal_flutter/focus_timer_notification',
  );

  FocusTimerNotificationActionHandler? _handler;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> sync(
    FocusTimerSession? session, {
    required int elapsedSeconds,
    required DateTime now,
  }) async {
    if (!_isAndroid) return;
    try {
      if (session == null) {
        await _channel.invokeMethod<void>('cancel');
        return;
      }
      final safeElapsed = elapsedSeconds < 0 ? 0 : elapsedSeconds;
      await _channel.invokeMethod<void>('show', {
        'habitKey': session.habitKey,
        'displayName': session.displayName,
        'colorArgb': session.colorArgb,
        'isRunning': session.isRunning,
        'elapsedSeconds': safeElapsed,
        'hasPendingSave': session.hasPendingSave,
      });
    } on MissingPluginException {
      // Widget 测试或无原生通道宿主下安全忽略。
    } on PlatformException {
      // 通知桥接异常不影响计时本身。
    }
  }

  @override
  void setActionHandler(FocusTimerNotificationActionHandler? handler) {
    _handler = handler;
    if (!_isAndroid) return;
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onAction' && call.arguments is String) {
        await _handler?.call(call.arguments as String);
      }
    });
    _consumePendingAction();
  }

  Future<void> _consumePendingAction() async {
    try {
      final pending = await _channel.invokeMethod<String>(
        'consumePendingAction',
      );
      if (pending != null && pending.isNotEmpty) {
        await _handler?.call(pending);
      }
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  @override
  void dispose() {
    setActionHandler(null);
  }
}
