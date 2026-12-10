import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:vibration/vibration.dart';
import 'auth_service.dart';
import 'emergency_service.dart';
import 'settings_service.dart';
import 'app_logger.dart';
import 'shake_pattern_detector.dart';
import 'sos_countdown.dart';

class ShakeDetectorService with WidgetsBindingObserver {
  static final _instance = ShakeDetectorService._();
  factory ShakeDetectorService() => _instance;
  ShakeDetectorService._() {
    countdown = SosCountdown(
      onSend: () async {
        if (AuthService().currentUser?.role != UserRole.elder ||
            !SettingsService().shakeSosEnabled)
          return;
        final ok = await EmergencyService().triggerSOS(source: 'shake');
        AppLogger.info(LogCategory.shake, 'Shake SOS backend result: $ok');
      },
    );
  }
  late final SosCountdown countdown;
  final _pattern = ShakePatternDetector();
  StreamSubscription<AccelerometerEvent>? _subscription;
  bool _started = false, _foreground = true;
  DateTime? _lastTrigger;
  bool get isRunning => _subscription != null;
  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    AuthService().addListener(_reconcile);
    SettingsService().addListener(_reconcile);
    _reconcile();
  }

  void _reconcile() {
    final enabled =
        _foreground &&
        AuthService().currentUser?.role == UserRole.elder &&
        SettingsService().shakeSosEnabled;
    if (!enabled) {
      _subscription?.cancel();
      _subscription = null;
      _pattern.reset();
      if (countdown.active) countdown.cancel();
      return;
    }
    _subscription ??=
        accelerometerEventStream(
          samplingPeriod: SensorInterval.gameInterval,
        ).listen(
          (e) {
            if (countdown.active) return;
            final now = DateTime.now();
            if (_lastTrigger != null &&
                now.difference(_lastTrigger!) < const Duration(seconds: 60))
              return;
            if (_pattern.add(e.x, e.y, e.z, now)) {
              _lastTrigger = now;
              countdown.start();
              Vibration.hasVibrator().then((yes) {
                if (yes) Vibration.vibrate(duration: 350);
              });
              AppLogger.info(
                LogCategory.shake,
                'Vigorous shake detected; 10-second cancellation window started',
              );
            }
          },
          onError: (Object e) {
            AppLogger.warn(LogCategory.shake, 'Accelerometer unavailable: $e');
            _subscription?.cancel();
            _subscription = null;
          },
        );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _reconcile();
  }

  void stop() {
    _subscription?.cancel();
    _subscription = null;
    if (countdown.active) countdown.cancel();
    _pattern.reset();
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      AuthService().removeListener(_reconcile);
      SettingsService().removeListener(_reconcile);
    }
    _started = false;
  }
}
