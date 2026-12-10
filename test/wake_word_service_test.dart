import 'dart:async';

import 'package:eldercare_ai/voice/speech_service.dart';
import 'package:eldercare_ai/voice/wake_word_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('recognizes Veda greetings with casing and punctuation', () {
    for (final greeting in [
      'hello veda',
      'yo veda',
      'hey veda',
      'Good morning, Veda!',
      'Hi Veda',
      'Namaste Veda',
      'नमस्ते वेदा।',
      'HEY WADA',
      'hello vader',
      'yeah vader',
      'your vader',
      'hey vader',
      'good morning vader',
    ]) {
      expect(
        WakeWordService.commandAfterGreeting(greeting),
        '',
        reason: greeting,
      );
    }
  });

  test('keeps the command after the greeting', () {
    expect(
      WakeWordService.commandAfterGreeting('noise, Hello, Veda! Show my meds'),
      'Show my meds',
    );
  });

  test('ignores mentions and partial word matches', () {
    for (final text in [
      'Veda called',
      'say Veda',
      'they veda',
      'hey Vedanta',
      'your Vader costume',
    ]) {
      expect(WakeWordService.commandAfterGreeting(text), isNull, reason: text);
    }
  });

  test(
    'Android keeps one wake stream until a greeting hands off the mic',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const wake = MethodChannel('com.eldercare/veda_wake');
      const permissions = MethodChannel(
        'flutter.baseflow.com/permissions/methods',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final started = Completer<int>();
      final stopping = Completer<void>();
      final released = Completer<void>();
      final woken = Completer<String>();
      final calls = <String>[];
      final service = WakeWordService(SpeechService.instance);
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(wake, null);
        messenger.setMockMethodCallHandler(permissions, null);
      });
      messenger.setMockMethodCallHandler(permissions, (call) async {
        return {for (final permission in call.arguments as List) permission: 1};
      });
      messenger.setMockMethodCallHandler(wake, (call) async {
        calls.add(call.method);
        if (call.method == 'start') {
          started.complete(call.arguments as int);
        } else if (call.method == 'stop') {
          stopping.complete();
          await released.future;
        }
        return null;
      });

      service.start(woken.complete);
      final session = await started.future.timeout(const Duration(seconds: 2));
      Future<void> utterance(String text) async {
        await messenger.handlePlatformMessage(
          wake.name,
          wake.codec.encodeMethodCall(
            MethodCall('utterance', {'session': session, 'text': text}),
          ),
          null,
        );
      }

      await utterance('some background conversation');
      expect(calls, ['start']);
      final handoff = utterance('Hey Vader show my meds');
      await stopping.future;
      expect(woken.isCompleted, isFalse);
      released.complete();
      await handoff;
      expect(await woken.future, 'show my meds');
      expect(calls, ['start', 'stop']);
    },
  );

  test('Android previews speech and submits only the completed turn', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const voice = MethodChannel('com.eldercare/veda_wake');
    const permissions = MethodChannel(
      'flutter.baseflow.com/permissions/methods',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final service = SpeechService.instance;
    final previews = <String>[];
    final results = <String>[];
    int? session;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(voice, null);
      messenger.setMockMethodCallHandler(permissions, null);
    });
    messenger.setMockMethodCallHandler(permissions, (call) async {
      return {for (final permission in call.arguments as List) permission: 1};
    });
    messenger.setMockMethodCallHandler(voice, (call) async {
      expect(call.method, 'startCommand');
      session = call.arguments as int;
      return null;
    });
    await service.startListening(
      localeId: 'en_IN',
      onPartial: previews.add,
      onResult: results.add,
      onTimeout: () => fail('The complete command should be delivered'),
    );
    Future<void> emit(String method, String text) async {
      await messenger.handlePlatformMessage(
        voice.name,
        voice.codec.encodeMethodCall(
          MethodCall(method, {'session': session, 'text': text}),
        ),
        null,
      );
    }

    await emit('partial', 'I feel tired');
    await emit('partial', 'I feel tired and have a headache');
    expect(previews, ['I feel tired', 'I feel tired and have a headache']);
    expect(results, isEmpty);
    expect(service.isListening, isTrue);
    await emit('command', 'I feel tired and have a headache');
    expect(results, ['I feel tired and have a headache']);
    expect(service.isListening, isFalse);
  });
}
