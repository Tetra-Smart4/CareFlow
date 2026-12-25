/// Shared phone normalization, validation, display formatting, and
/// privacy-safe missed-dose relationship copy helpers.
///
/// Mirrors `public.normalize_phone_in(text)` in PostgreSQL and
/// `supabase/functions/_shared/phone.ts` in Edge Functions.
class PhoneUtils {
  PhoneUtils._();

  static final RegExp _emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final RegExp _phoneCharsRegex = RegExp(r'^[\d+\s\-()./]+$');
  static final RegExp _stripPunctuation = RegExp(r'[\s\-()./]+');
  static final RegExp _nonDigits = RegExp(r'\D');

  static const Set<String> allowedPatientRelationLabels = {
    'son',
    'daughter',
    'father',
    'mother',
    'parent',
    'spouse',
    'husband',
    'wife',
    'brother',
    'sister',
    'child',
    'guardian',
    'family member',
  };

  /// Returns true when [raw] looks like an email address.
  static bool looksLikeEmail(String raw) {
    final s = raw.trim();
    return _emailRegex.hasMatch(s);
  }

  /// Returns true when [raw] contains no `@`, only phone characters, and
  /// 10–15 digits.
  static bool looksLikePhone(String raw) {
    final s = raw.trim();
    if (s.isEmpty || s.contains('@')) return false;
    if (!_phoneCharsRegex.hasMatch(s)) return false;
    final digits = s.replaceAll(_nonDigits, '');
    return digits.length >= 10 && digits.length <= 15;
  }

  /// Normalizes Indian mobile numbers to canonical `+91XXXXXXXXXX`, while
  /// keeping other country codes with a leading `+`.
  ///
  /// Examples:
  /// - `'9876543210'`       -> `'+919876543210'`
  /// - `'09876543210'`      -> `'+919876543210'`
  /// - `'919876543210'`     -> `'+919876543210'`
  /// - `'+91 98765 43210'`  -> `'+919876543210'`
  /// - `'+1 (415) 5552671'` -> `'+14155552671'`
  static String? normalizePhoneIn(String? raw) {
    if (raw == null) return null;
    final stripped = raw.trim().replaceAll(_stripPunctuation, '');
    if (stripped.isEmpty) return null;

    var hasPlus = stripped.startsWith('+');
    var digits = stripped.replaceAll(_nonDigits, '');
    if (digits.isEmpty) return null;

    if (!hasPlus && digits.startsWith('00') && digits.length >= 12) {
      digits = digits.substring(2);
      hasPlus = true;
    }

    if (hasPlus) {
      if (digits.startsWith('91') && digits.length == 12) {
        return '+91${digits.substring(2)}';
      }
      if (digits.length >= 7 && digits.length <= 15) {
        return '+$digits';
      }
      return null;
    }

    if (digits.length == 10) {
      return '+91$digits';
    }
    if (digits.length == 11 && digits.startsWith('0')) {
      return '+91${digits.substring(1)}';
    }
    if (digits.length == 12 && digits.startsWith('91')) {
      return '+91${digits.substring(2)}';
    }
    if (digits.length >= 11 && digits.length <= 15) {
      return '+$digits';
    }
    return null;
  }

  /// Extracts digits only (preserving a single leading `+` when present) for
  /// safe `tel:` URI launching.
  static String sanitizeForDialer(String? raw) {
    if (raw == null) return '';
    final normalized = normalizePhoneIn(raw);
    if (normalized != null) return normalized;
    final trimmed = raw.trim();
    final hasPlus = trimmed.startsWith('+');
    final digits = trimmed.replaceAll(_nonDigits, '');
    if (digits.isEmpty) return '';
    return hasPlus ? '+$digits' : digits;
  }

  /// Formats a phone number nicely for large elder-friendly display.
  static String formatPhoneDisplay(String? raw) {
    final normalized = normalizePhoneIn(raw);
    if (normalized == null) return (raw ?? '').trim();
    if (normalized.startsWith('+91') && normalized.length == 13) {
      final local = normalized.substring(3);
      return '+91 ${local.substring(0, 5)} ${local.substring(5)}';
    }
    return normalized;
  }

  /// Extracts the first name safely from a full name string.
  static String extractFirstName(
    String? fullName, {
    String fallback = 'Family member',
  }) {
    final clean = (fullName ?? '').trim();
    if (clean.isEmpty) return fallback;
    return clean.split(RegExp(r'\s+')).first;
  }

  /// Formats natural, privacy-safe missed-dose relationship copy without ever
  /// misgendering or exposing medicine names / diagnoses.
  static String formatMissedDoseRelationshipCopy({
    required String patientName,
    String? patientRelationLabel,
    required String scheduledTimeLabel,
  }) {
    final first = extractFirstName(
      patientName,
      fallback: 'Your family member',
    );
    final time = scheduledTimeLabel.trim().isEmpty
        ? 'scheduled time'
        : scheduledTimeLabel.trim();
    final rel = (patientRelationLabel ?? '').trim().toLowerCase();
    if (rel.isNotEmpty && allowedPatientRelationLabels.contains(rel)) {
      return 'Your $rel $first missed a daily dose ($time).';
    }
    return '$first missed a daily dose ($time).';
  }
}
