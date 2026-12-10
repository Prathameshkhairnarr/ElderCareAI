import 'dart:async';
import 'package:flutter/foundation.dart';

class SosCountdown extends ChangeNotifier {
  SosCountdown({required this.onSend});
  final Future<void> Function() onSend;
  Timer? _timer;
  int remaining = 0;
  bool practice = false;
  String? result;
  bool get active => remaining > 0;
  void start({bool test = false}) {
    if (active) return;
    practice = test;
    remaining = 10;
    result = null;
    notifyListeners();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      remaining--;
      if (remaining <= 0) {
        _timer?.cancel();
        _finish();
      } else {
        notifyListeners();
      }
    });
  }

  void cancel() {
    _timer?.cancel();
    remaining = 0;
    result = 'Cancelled — no SOS sent';
    notifyListeners();
  }

  Future<void> sendNow() async {
    if (!active) return;
    _timer?.cancel();
    remaining = 0;
    await _finish();
  }

  Future<void> _finish() async {
    result = practice ? 'Practice complete — no SOS sent' : 'Sending SOS…';
    notifyListeners();
    if (!practice) {
      try {
        await onSend();
      } catch (_) {
        result = 'SOS could not be sent';
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
