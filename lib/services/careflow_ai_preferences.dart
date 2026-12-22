import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted CareFlow AI preferences for language (`en` | `te` | `hi`)
/// and reading level (`simple` | `detailed`).
class CareFlowAiPreferences {
  CareFlowAiPreferences._();

  static const String languageKey = 'careflow_ai_language';
  static const String detailLevelKey = 'careflow_ai_detail_level';

  static const List<Map<String, String>> languageOptions = [
    {'code': 'en', 'label': 'English', 'short': 'EN', 'ttsLocale': 'en-IN'},
    {'code': 'te', 'label': 'తెలుగు', 'short': 'TE', 'ttsLocale': 'te-IN'},
    {'code': 'hi', 'label': 'हिन्दी', 'short': 'HI', 'ttsLocale': 'hi-IN'},
  ];

  static const List<Map<String, String>> detailOptions = [
    {'code': 'simple', 'label': 'Simple'},
    {'code': 'detailed', 'label': 'Detailed'},
  ];

  static String normalizeLanguage(String? raw) {
    final lower = (raw ?? 'en').trim().toLowerCase();
    if (lower == 'te' || lower == 'telugu' || lower.startsWith('te-')) return 'te';
    if (lower == 'hi' || lower == 'hindi' || lower.startsWith('hi-')) return 'hi';
    return 'en';
  }

  static String normalizeDetailLevel(String? raw) {
    final lower = (raw ?? 'simple').trim().toLowerCase();
    if (lower == 'detailed' || lower == 'detail' || lower == 'full') {
      return 'detailed';
    }
    return 'simple';
  }

  static String ttsLocaleForLanguage(String languageCode) {
    switch (normalizeLanguage(languageCode)) {
      case 'te':
        return 'te-IN';
      case 'hi':
        return 'hi-IN';
      default:
        return 'en-IN';
    }
  }

  static String labelForLanguage(String languageCode) {
    switch (normalizeLanguage(languageCode)) {
      case 'te':
        return 'తెలుగు';
      case 'hi':
        return 'हिन्दी';
      default:
        return 'English';
    }
  }

  static Future<String> loadLanguage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return normalizeLanguage(prefs.getString(languageKey));
    } catch (e) {
      debugPrint('[CareFlowAiPreferences] loadLanguage fallback: $e');
      return 'en';
    }
  }

  static Future<String> loadDetailLevel() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return normalizeDetailLevel(prefs.getString(detailLevelKey));
    } catch (e) {
      debugPrint('[CareFlowAiPreferences] loadDetailLevel fallback: $e');
      return 'simple';
    }
  }

  static Future<void> saveLanguage(String code) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(languageKey, normalizeLanguage(code));
    } catch (e) {
      debugPrint('[CareFlowAiPreferences] saveLanguage failed: $e');
    }
  }

  static Future<void> saveDetailLevel(String level) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(detailLevelKey, normalizeDetailLevel(level));
    } catch (e) {
      debugPrint('[CareFlowAiPreferences] saveDetailLevel failed: $e');
    }
  }
}
