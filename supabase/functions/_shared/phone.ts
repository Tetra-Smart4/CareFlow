// ============================================================================
// CAREFLOW SHARED PHONE & RELATIONSHIP HELPERS
// Matches public.normalize_phone_in(text) in PostgreSQL and PhoneUtils in Dart.
// ============================================================================

export function looksLikeEmail(raw: string): boolean {
  const s = raw.trim();
  return /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(s);
}

export function looksLikePhone(raw: string): boolean {
  const s = raw.trim();
  if (!s || s.includes("@")) return false;
  if (!/^[\d+\s\-()./]+$/.test(s)) return false;
  const digits = s.replace(/\D/g, "");
  return digits.length >= 10 && digits.length <= 15;
}

export function normalizePhoneIn(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const stripped = raw.trim().replace(/[\s\-()./]+/g, "");
  if (!stripped) return null;

  let hasPlus = stripped.startsWith("+");
  let digits = stripped.replace(/\D/g, "");
  if (!digits) return null;

  // Handle international 00 prefix (e.g. 00919876543210 -> +919876543210)
  if (!hasPlus && digits.startsWith("00") && digits.length >= 12) {
    digits = digits.slice(2);
    hasPlus = true;
  }

  if (hasPlus) {
    if (digits.startsWith("91") && digits.length === 12) {
      return `+91${digits.slice(2)}`;
    }
    if (digits.length >= 7 && digits.length <= 15) {
      return `+${digits}`;
    }
    return null;
  }

  if (digits.length === 10) {
    return `+91${digits}`;
  }
  if (digits.length === 11 && digits.startsWith("0")) {
    return `+91${digits.slice(1)}`;
  }
  if (digits.length === 12 && digits.startsWith("91")) {
    return `+91${digits.slice(2)}`;
  }
  if (digits.length >= 11 && digits.length <= 15) {
    return `+${digits}`;
  }

  return null;
}

export function last10Digits(raw: string | null | undefined): string {
  const digits = (raw ?? "").replace(/\D/g, "");
  return digits.length >= 10 ? digits.slice(-10) : digits;
}

const ALLOWED_PATIENT_RELATIONS = new Set([
  "son",
  "daughter",
  "father",
  "mother",
  "parent",
  "spouse",
  "husband",
  "wife",
  "brother",
  "sister",
  "child",
  "guardian",
  "family member",
]);

/**
 * Formats natural, privacy-safe missed-dose copy without leaking medicine name,
 * dosage, or diagnosis — and without ever misgendering the patient.
 */
export function formatMissedDoseRelationshipCopy({
  patientFirstName,
  patientRelationLabel,
  scheduledTimeLabel,
}: {
  patientFirstName: string;
  patientRelationLabel?: string | null;
  scheduledTimeLabel: string;
}): string {
  const cleanName = patientFirstName.trim() || "Your family member";
  const cleanTime = scheduledTimeLabel.trim() || "scheduled time";
  const rel = (patientRelationLabel ?? "").trim().toLowerCase();

  if (rel && ALLOWED_PATIENT_RELATIONS.has(rel)) {
    return `Your ${rel} ${cleanName} missed a daily dose (${cleanTime}).`;
  }
  return `${cleanName} missed a daily dose (${cleanTime}).`;
}
