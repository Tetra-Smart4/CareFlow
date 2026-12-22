import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'careflow_ai_preferences.dart';

/// Result returned when starting Read Aloud (TTS) playback.
class CareFlowTtsResult {
  const CareFlowTtsResult({
    required this.started,
    required this.usedLocale,
    this.fallbackMessage,
  });

  final bool started;
  final String usedLocale;
  final String? fallbackMessage;
}

/// Reusable Read Aloud service supporting English (`en-IN`), Telugu (`te-IN`),
/// and Hindi (`hi-IN`), with graceful fallback to `en-IN` if a device lacks
/// the requested regional voice pack.
class CareFlowTtsService {
  CareFlowTtsService._();

  static final CareFlowTtsService instance = CareFlowTtsService._();

  FlutterTts? _tts;
  bool _initialized = false;

  /// Tracks the currently playing message/card ID (null when idle).
  final ValueNotifier<String?> activeIdNotifier = ValueNotifier<String?>(null);

  /// Strips markdown links, bold/italic markers, URLs, and extra symbols
  /// so TTS reads natural sentences without saying "asterisk" or "https".
  static String sanitizeTextForSpeech(String raw) {
    var text = raw;
    // Convert [Label](scheme:target) -> Label
    text = text.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]+\)'),
      (m) => m.group(1) ?? '',
    );
    // Strip raw URLs
    text = text.replaceAll(RegExp(r'https?://\S+'), '');
    // Strip bold/italic/code/header markdown markers
    text = text.replaceAll(RegExp(r'[*_`#]+'), '');
    // Replace bullet prefixes with clean pauses
    text = text.replaceAll(RegExp(r'(^|\n)\s*[•\-]\s+'), r'$1');
    // Replace arrow symbols with spoken words
    text = text.replaceAll('→', ' to ').replaceAll('↑', ' up ').replaceAll('↓', ' down ');
    // Collapse newlines/whitespace into clean natural pauses
    text = text.replaceAll(RegExp(r'\n+'), '. ');
    text = text.replaceAll(RegExp(r'\.\s*\.+'), '. ');
    text = text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    return text;
  }

  Future<void> _ensureInitialized() async {
    if (_initialized && _tts != null) return;
    final tts = FlutterTts();
    try {
      await tts.setSpeechRate(kIsWeb ? 0.95 : 0.48);
      await tts.setVolume(1.0);
      await tts.setPitch(1.0);
      tts.setCompletionHandler(() {
        activeIdNotifier.value = null;
      });
      tts.setCancelHandler(() {
        activeIdNotifier.value = null;
      });
      tts.setErrorHandler((_) {
        activeIdNotifier.value = null;
      });
    } catch (e) {
      debugPrint('[CareFlowTtsService] init warning: $e');
    }
    _tts = tts;
    _initialized = true;
  }

  Future<CareFlowTtsResult> toggleSpeak({
    required String id,
    required String text,
    String languageCode = 'en',
  }) async {
    if (activeIdNotifier.value == id) {
      await stop();
      return const CareFlowTtsResult(started: false, usedLocale: 'en-IN');
    }
    return speak(id: id, text: text, languageCode: languageCode);
  }

  Future<CareFlowTtsResult> speak({
    required String id,
    required String text,
    String languageCode = 'en',
  }) async {
    final cleanText = sanitizeTextForSpeech(text);
    if (cleanText.isEmpty) {
      return const CareFlowTtsResult(
        started: false,
        usedLocale: 'en-IN',
        fallbackMessage: 'Nothing to read aloud.',
      );
    }

    final normLang = CareFlowAiPreferences.normalizeLanguage(languageCode);
    final desiredLocale = CareFlowAiPreferences.ttsLocaleForLanguage(normLang);
    String usedLocale = desiredLocale;
    String? fallbackMessage;

    try {
      await _ensureInitialized();
      final tts = _tts!;
      await tts.stop();

      var supported = true;
      if (normLang != 'en') {
        try {
          final isAvailable = await tts.isLanguageAvailable(desiredLocale);
          supported = isAvailable == true ||
              isAvailable == 1 ||
              isAvailable?.toString().toLowerCase() == 'true';
        } catch (_) {
          // On browsers/devices where isLanguageAvailable throws, try setting directly
          supported = true;
        }
      }

      if (!supported) {
        usedLocale = 'en-IN';
        final langLabel = normLang == 'te' ? 'Telugu' : 'Hindi';
        fallbackMessage =
            '$langLabel voice is not installed on this device; reading in English.';
        await tts.setLanguage('en-IN');
      } else {
        try {
          final res = await tts.setLanguage(desiredLocale);
          if (normLang != 'en' && res == 0) {
            usedLocale = 'en-IN';
            final langLabel = normLang == 'te' ? 'Telugu' : 'Hindi';
            fallbackMessage =
                '$langLabel voice is not installed on this device; reading in English.';
            await tts.setLanguage('en-IN');
          }
        } catch (_) {
          usedLocale = 'en-IN';
          if (normLang != 'en') {
            final langLabel = normLang == 'te' ? 'Telugu' : 'Hindi';
            fallbackMessage =
                '$langLabel voice is unavailable on this device; reading in English.';
          }
          try {
            await tts.setLanguage('en-IN');
          } catch (_) {}
        }
      }

      activeIdNotifier.value = id;
      await tts.speak(cleanText);
      return CareFlowTtsResult(
        started: true,
        usedLocale: usedLocale,
        fallbackMessage: fallbackMessage,
      );
    } catch (e) {
      debugPrint('[CareFlowTtsService] speak failed: $e');
      activeIdNotifier.value = null;
      return const CareFlowTtsResult(
        started: false,
        usedLocale: 'en-IN',
        fallbackMessage: 'Read Aloud is unavailable on this device right now.',
      );
    }
  }

  Future<void> stop() async {
    activeIdNotifier.value = null;
    try {
      await _tts?.stop();
    } catch (e) {
      debugPrint('[CareFlowTtsService] stop warning: $e');
    }
  }
}
