import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MethodChannel;

import '../constants/languages.dart';

/// Bridges Flutter to native Android `SpeechRecognizer` via `lexilearn/speech`.
class SpeechRecognitionService {
  SpeechRecognitionService() {
    if (!kIsWeb) {
      _channel.setMethodCallHandler((call) async {
        switch (call.method) {
          case 'onPartialResult':
            final text = (call.arguments as String?)?.trim() ?? '';
            if (text.isNotEmpty) onPartialResult?.call(text);
          case 'onFinalResult':
            final text = (call.arguments as String?)?.trim() ?? '';
            if (text.isNotEmpty) onFinalResult?.call(text);
          case 'onStateChanged':
            final state = (call.arguments as String?) ?? 'idle';
            _isListening = state == 'listening';
            onListeningChanged?.call(_isListening);
          case 'onError':
            final msg = (call.arguments as String?)?.trim() ?? '';
            if (msg.isNotEmpty) onError?.call(msg);
        }
      });
    }
  }

  static const MethodChannel _channel = MethodChannel('lexilearn/speech');

  bool _isListening = false;
  bool get isListening => _isListening;

  void Function(String partial)? onPartialResult;
  void Function(String finalText)? onFinalResult;
  void Function(bool listening)? onListeningChanged;
  void Function(String message)? onError;

  Future<bool> isAvailable() async {
    if (kIsWeb) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('isAvailable');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<({bool started, bool permissionRequested, String? error})>
      startListening(String languageCode) async {
    if (kIsWeb) {
      return (
        started: false,
        permissionRequested: false,
        error:
            'Use the LexiLearn Web app or Android app for live microphone speech recognition.',
      );
    }
    final locale = SupportedLanguages.byCode(languageCode).ttsLocale;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'startListening',
        {'locale': locale},
      );
      final started = raw?['started'] == true;
      final perm = raw?['permissionRequested'] == true;
      final err = raw?['error']?.toString();
      if (started) {
        _isListening = true;
      }
      return (started: started, permissionRequested: perm, error: err);
    } catch (e) {
      return (
        started: false,
        permissionRequested: false,
        error: 'Speech recognition unavailable: $e',
      );
    }
  }

  Future<void> stopListening() async {
    _isListening = false;
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod('stopListening');
    } catch (_) {}
  }

  void clearCallbacks() {
    onPartialResult = null;
    onFinalResult = null;
    onListeningChanged = null;
    onError = null;
  }
}
