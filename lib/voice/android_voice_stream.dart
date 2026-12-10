import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Routes Android audio stream events to their owning wake or command session.
class AndroidVoiceStream {
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static int _nextSession = 0;
  static final _callbacks = <int, Future<void> Function(MethodCall)>{};
  static final _channel = _createChannel();

  final int session = ++_nextSession;

  static MethodChannel _createChannel() {
    const channel = MethodChannel('com.eldercare/veda_wake');
    channel.setMethodCallHandler((call) async {
      final session = (call.arguments as Map)['session'] as int;
      await _callbacks[session]?.call(call);
    });
    return channel;
  }

  Future<void> start(
    Future<void> Function(MethodCall) onEvent, {
    bool command = false,
  }) async {
    _callbacks[session] = onEvent;
    try {
      await _channel.invokeMethod<void>(
        command ? 'startCommand' : 'start',
        session,
      );
    } catch (_) {
      detach();
      rethrow;
    }
  }

  void detach() => _callbacks.remove(session);

  Future<void> stop() async {
    detach();
    try {
      await _channel.invokeMethod<void>('stop', session);
    } on MissingPluginException {
      // The Android engine has already detached.
    }
  }

  Future<void> finish() => _channel.invokeMethod<void>('finish', session);
}
