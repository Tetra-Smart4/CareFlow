// Canonical lab biomarker normalization, deterministic Indian lab unit conversion,
// traffic-light classification, and cross-date longitudinal trend computation.
// Shared between `careflow-analyze-report` and `careflow-health-chat` so both
// enforce identical keys, unit checks, and comparisons.

export interface BiomarkerSpec {
  key: string;
  label: string;
  category: string;
  specialty: string;
  direction: "up_bad" | "down_bad" | "both_bad";
  canonicalUnit: string;
}

export interface CanonicalMetric {
  canonical_test_key: string;
  canonical_label: string;
  canonical_value: number | null;
  canonical_unit: string;
  unit_converted: boolean;
  unit_compatible: boolean;
  raw_name: string;
  raw_value: string;
  raw_unit: string;
  normal_range: string;
  status: string;
  confidence: "high" | "medium" | "low";
  simple_meaning: string;
}

export interface BiomarkerTrendDiff {
  canonical_test_key: string;
  marker: string;
  category: string;
  specialty: string;
  previous_date: string;
  previous_value: string;
  previous_canonical_value: number;
  current_date: string;
  current_value: string;
  current_canonical_value: number;
  unit: string;
  pct_change: number;
  direction: "up" | "down" | "stable";
  worsened: boolean;
  citation: string;
}

export function parseNumericMarker(raw: unknown): number | null {
  const cleaned = String(raw ?? "").replace(/,/g, "").trim();
  const m = cleaned.match(/-?\d+(?:\.\d+)?/);
  if (!m) return null;
  const val = Number(m[0]);
  return Number.isFinite(val) ? val : null;
}

export function normalizeConfidence(raw: unknown, fallback: "high" | "medium" | "low" = "medium"): "high" | "medium" | "low" {
  const lower = String(raw ?? "").trim().toLowerCase();
  if (lower === "high" || lower === "medium" || lower === "low") return lower;
  return fallback;
}

/**
 * Resolves a printed test name to a specific canonical key.
 * Deliberately separates ALT vs AST (never collapses into "liver_enzyme") and
 * separates Fasting vs Post-Meal vs Random vs Unspecified Blood Glucose so
 * incompatible clinical contexts are never wrongly compared.
 */
export function resolveBiomarkerSpec(rawName: string): BiomarkerSpec | null {
  const n = rawName.toLowerCase().trim();
  if (!n) return null;

  if (/\bhba1c\b|\ba1c\b|glycated\s*h/i.test(n)) {
    return {
      key: "hba1c",
      label: "HbA1c",
      category: "Metabolic/Diabetes",
      specialty: "Endocrinology",
      direction: "up_bad",
      canonicalUnit: "%",
    };
  }

  if (/\bfasting\b.*(?:sugar|glucose)|\bfbs\b|\bfpg\b/i.test(n)) {
    return {
      key: "glucose_fasting",
      label: "Fasting Blood Sugar",
      category: "Metabolic/Diabetes",
      specialty: "Endocrinology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/(?:post[\s-]*(?:prandial|meal)|ppbs|pppg|\bpp\b.*(?:sugar|glucose))/i.test(n)) {
    return {
      key: "glucose_post_meal",
      label: "Post-Meal Blood Sugar",
      category: "Metabolic/Diabetes",
      specialty: "Endocrinology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/(?:random|rbs|casual).*(?:sugar|glucose)|\brbs\b/i.test(n)) {
    return {
      key: "glucose_random",
      label: "Random Blood Sugar",
      category: "Metabolic/Diabetes",
      specialty: "Endocrinology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/\b(?:blood\s*sugar|blood\s*glucose|glucose|plasma\s*glucose)\b/i.test(n)) {
    return {
      key: "glucose_unspecified",
      label: "Blood Sugar (Unspecified)",
      category: "Metabolic/Diabetes",
      specialty: "Endocrinology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/\bldl\b/i.test(n)) {
    return {
      key: "ldl",
      label: "LDL Cholesterol",
      category: "Cardiac",
      specialty: "Cardiology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/\bhdl\b/i.test(n)) {
    return {
      key: "hdl",
      label: "HDL Cholesterol",
      category: "Cardiac",
      specialty: "Cardiology",
      direction: "down_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/triglyceride/i.test(n)) {
    return {
      key: "triglycerides",
      label: "Triglycerides",
      category: "Cardiac",
      specialty: "Cardiology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/total\s*cholesterol|^cholesterol$/i.test(n)) {
    return {
      key: "cholesterol_total",
      label: "Total Cholesterol",
      category: "Cardiac",
      specialty: "Cardiology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/creatinine/i.test(n)) {
    return {
      key: "creatinine",
      label: "Serum Creatinine",
      category: "Renal",
      specialty: "Nephrology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/\bbun\b|blood\s*urea\s*nitrogen/i.test(n)) {
    return {
      key: "bun",
      label: "Blood Urea Nitrogen (BUN)",
      category: "Renal",
      specialty: "Nephrology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/\burea\b/i.test(n)) {
    return {
      key: "urea",
      label: "Blood Urea",
      category: "Renal",
      specialty: "Nephrology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/hemoglobin|haemoglobin|\bhb\b/i.test(n)) {
    return {
      key: "hemoglobin",
      label: "Hemoglobin",
      category: "Hematology",
      specialty: "General Physician",
      direction: "down_bad",
      canonicalUnit: "g/dL",
    };
  }

  if (/platelet|\bplt\b/i.test(n)) {
    return {
      key: "platelets",
      label: "Platelets",
      category: "Hematology",
      specialty: "General Physician",
      direction: "down_bad",
      canonicalUnit: "10^3/uL",
    };
  }

  if (/\bwbc\b|white\s*blood|total\s*leucocyte|total\s*leukocyte|\btlc\b/i.test(n)) {
    return {
      key: "wbc",
      label: "WBC (White Blood Cells)",
      category: "Hematology",
      specialty: "General Physician",
      direction: "both_bad",
      canonicalUnit: "10^3/uL",
    };
  }

  if (/\btsh\b|thyroid\s*stimulating/i.test(n)) {
    return {
      key: "tsh",
      label: "TSH (Thyroid)",
      category: "Thyroid",
      specialty: "Endocrinology",
      direction: "both_bad",
      canonicalUnit: "mIU/L",
    };
  }

  if (/\bsgpt\b|\balt\b|alanine\s*aminotransferase/i.test(n)) {
    return {
      key: "alt",
      label: "ALT (SGPT)",
      category: "Liver",
      specialty: "Gastroenterology",
      direction: "up_bad",
      canonicalUnit: "U/L",
    };
  }

  if (/\bsgot\b|\bast\b|aspartate\s*aminotransferase/i.test(n)) {
    return {
      key: "ast",
      label: "AST (SGOT)",
      category: "Liver",
      specialty: "Gastroenterology",
      direction: "up_bad",
      canonicalUnit: "U/L",
    };
  }

  if (/total\s*bilirubin|bilirubin\s*total|\bt\.?\s*bilirubin\b/i.test(n)) {
    return {
      key: "bilirubin_total",
      label: "Total Bilirubin",
      category: "Liver",
      specialty: "Gastroenterology",
      direction: "up_bad",
      canonicalUnit: "mg/dL",
    };
  }

  if (/vitamin\s*d|25[\s-]*oh.*vit/i.test(n)) {
    return {
      key: "vitamin_d",
      label: "Vitamin D",
      category: "Nutrition",
      specialty: "General Physician",
      direction: "down_bad",
      canonicalUnit: "ng/mL",
    };
  }

  if (/vitamin\s*b\s*12|\bb12\b/i.test(n)) {
    return {
      key: "vitamin_b12",
      label: "Vitamin B12",
      category: "Nutrition",
      specialty: "General Physician",
      direction: "down_bad",
      canonicalUnit: "pg/mL",
    };
  }

  return null;
}

function normalizeUnitToken(rawUnit: string): string {
  return String(rawUnit ?? "")
    .trim()
    .toLowerCase()
    .replace(/µ|μ/g, "u")
    .replace(/×|\*/g, "x")
    .replace(/\s+/g, "")
    .replace(/per/g, "/");
}

function roundSig(val: number, decimals = 2): number {
  const factor = 10 ** decimals;
  return Math.round(val * factor) / factor;
}

/**
 * Converts common Indian lab units into the canonical unit for a biomarker.
 * Returns `compatible: false` whenever units cannot be safely converted so raw
 * mismatched numbers are NEVER compared across dates.
 */
export function convertToCanonicalUnit(
  specKey: string,
  value: number,
  rawUnit: string,
  canonicalUnit: string,
): { value: number; unit: string; converted: boolean; compatible: boolean } {
  const u = normalizeUnitToken(rawUnit);
  if (!u) {
    // Missing unit cannot be verified as compatible for cross-date conversion.
    return { value, unit: canonicalUnit, converted: false, compatible: false };
  }

  // Glucose (mg/dL <-> mmol/L)
  if (
    specKey === "glucose_fasting" ||
    specKey === "glucose_post_meal" ||
    specKey === "glucose_random" ||
    specKey === "glucose_unspecified"
  ) {
    if (u === "mg/dl" || u === "mg%") {
      return { value: roundSig(value, 1), unit: "mg/dL", converted: false, compatible: true };
    }
    if (u === "mmol/l") {
      return { value: roundSig(value * 18.0182, 1), unit: "mg/dL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // HbA1c (% <-> mmol/mol via NGSP formula)
  if (specKey === "hba1c") {
    if (u === "%" || u === "percent") {
      return { value: roundSig(value, 2), unit: "%", converted: false, compatible: true };
    }
    if (u === "mmol/mol") {
      return { value: roundSig((value / 10.929) + 2.15, 2), unit: "%", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // Cholesterol & LDL / HDL (mg/dL <-> mmol/L)
  if (specKey === "ldl" || specKey === "hdl" || specKey === "cholesterol_total") {
    if (u === "mg/dl" || u === "mg%") {
      return { value: roundSig(value, 1), unit: "mg/dL", converted: false, compatible: true };
    }
    if (u === "mmol/l") {
      return { value: roundSig(value * 38.67, 1), unit: "mg/dL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // Triglycerides (mg/dL <-> mmol/L)
  if (specKey === "triglycerides") {
    if (u === "mg/dl" || u === "mg%") {
      return { value: roundSig(value, 1), unit: "mg/dL", converted: false, compatible: true };
    }
    if (u === "mmol/l") {
      return { value: roundSig(value * 88.57, 1), unit: "mg/dL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // Creatinine (mg/dL <-> umol/L)
  if (specKey === "creatinine") {
    if (u === "mg/dl" || u === "mg%") {
      return { value: roundSig(value, 2), unit: "mg/dL", converted: false, compatible: true };
    }
    if (u === "umol/l" || u === "micromol/l") {
      return { value: roundSig(value / 88.4, 2), unit: "mg/dL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // Urea (mg/dL <-> mmol/L)
  if (specKey === "urea") {
    if (u === "mg/dl" || u === "mg%") {
      return { value: roundSig(value, 1), unit: "mg/dL", converted: false, compatible: true };
    }
    if (u === "mmol/l") {
      return { value: roundSig(value * 6.006, 1), unit: "mg/dL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // BUN (mg/dL <-> mmol/L)
  if (specKey === "bun") {
    if (u === "mg/dl" || u === "mg%") {
      return { value: roundSig(value, 1), unit: "mg/dL", converted: false, compatible: true };
    }
    if (u === "mmol/l") {
      return { value: roundSig(value * 2.801, 1), unit: "mg/dL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // Hemoglobin (g/dL, g%, gm/dL, grams/dL <-> g/L)
  if (specKey === "hemoglobin") {
    if (u === "g/dl" || u === "g%" || u === "gm/dl" || u === "gms/dl" || u === "grams/dl" || u === "gm%") {
      return { value: roundSig(value, 2), unit: "g/dL", converted: false, compatible: true };
    }
    if (u === "g/l" || u === "gm/l") {
      return { value: roundSig(value / 10, 2), unit: "g/dL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // Platelets & WBC (canonical: 10^3/uL)
  if (specKey === "platelets" || specKey === "wbc") {
    if (
      u === "10^3/ul" ||
      u === "x10^3/ul" ||
      u === "10e3/ul" ||
      u === "k/ul" ||
      u === "thousand/ul" ||
      u === "thousands/cumm" ||
      u === "10^9/l" ||
      u === "x10^9/l" ||
      u === "k/cumm" ||
      u === "k/mm3"
    ) {
      return { value: roundSig(value, 2), unit: "10^3/uL", converted: false, compatible: true };
    }
    if (
      u === "lakhs/cumm" ||
      u === "lakh/cumm" ||
      u === "lakhs/mm3" ||
      u === "lakh/mm3" ||
      u === "lakhs/ul" ||
      u === "lacs/cumm" ||
      u === "10^5/ul" ||
      u === "x10^5/ul"
    ) {
      return { value: roundSig(value * 100, 2), unit: "10^3/uL", converted: true, compatible: true };
    }
    if (
      u === "cells/cumm" ||
      u === "cells/cu.mm" ||
      u === "/cumm" ||
      u === "/cu.mm" ||
      u === "/mm3" ||
      u === "cells/mm3" ||
      u === "/ul" ||
      u === "cells/ul"
    ) {
      return { value: roundSig(value / 1000, 2), unit: "10^3/uL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // TSH (mIU/L, uIU/mL, mU/L are 1:1 equivalent)
  if (specKey === "tsh") {
    if (u === "miu/l" || u === "uiu/ml" || u === "mu/l" || u === "miu/ml") {
      return { value: roundSig(value, 3), unit: "mIU/L", converted: false, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // Liver enzymes ALT / AST (U/L, IU/L 1:1 equivalent)
  if (specKey === "alt" || specKey === "ast") {
    if (u === "u/l" || u === "iu/l") {
      return { value: roundSig(value, 1), unit: "U/L", converted: false, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // Total Bilirubin (mg/dL <-> umol/L)
  if (specKey === "bilirubin_total") {
    if (u === "mg/dl" || u === "mg%") {
      return { value: roundSig(value, 2), unit: "mg/dL", converted: false, compatible: true };
    }
    if (u === "umol/l") {
      return { value: roundSig(value / 17.1, 2), unit: "mg/dL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // Vitamin D (ng/mL <-> nmol/L)
  if (specKey === "vitamin_d") {
    if (u === "ng/ml") {
      return { value: roundSig(value, 2), unit: "ng/mL", converted: false, compatible: true };
    }
    if (u === "nmol/l") {
      return { value: roundSig(value / 2.496, 2), unit: "ng/mL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  // Vitamin B12 (pg/mL <-> pmol/L)
  if (specKey === "vitamin_b12") {
    if (u === "pg/ml") {
      return { value: roundSig(value, 1), unit: "pg/mL", converted: false, compatible: true };
    }
    if (u === "pmol/l") {
      return { value: roundSig(value / 0.738, 1), unit: "pg/mL", converted: true, compatible: true };
    }
    return { value, unit: rawUnit, converted: false, compatible: false };
  }

  return {
    value,
    unit: rawUnit || canonicalUnit,
    converted: false,
    compatible: normalizeUnitToken(canonicalUnit) === u,
  };
}

export function buildCanonicalMetric(raw: {
  name: string;
  canonical_test_key?: string;
  value: string;
  unit: string;
  normal_range: string;
  status: string;
  confidence?: string;
  simple_meaning?: string;
}): CanonicalMetric {
  const spec = resolveBiomarkerSpec(raw.name) ??
    (raw.canonical_test_key ? resolveBiomarkerSpec(raw.canonical_test_key.replace(/_/g, " ")) : null);
  const fallbackKey = raw.name
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "_")
    .replace(/^_+|_+$/g, "");
  const num = parseNumericMarker(raw.value);

  if (spec && num !== null) {
    const conv = convertToCanonicalUnit(spec.key, num, raw.unit, spec.canonicalUnit);
    return {
      canonical_test_key: spec.key,
      canonical_label: spec.label,
      canonical_value: conv.compatible ? conv.value : null,
      canonical_unit: conv.compatible ? conv.unit : raw.unit,
      unit_converted: conv.converted,
      unit_compatible: conv.compatible,
      raw_name: raw.name,
      raw_value: raw.value,
      raw_unit: raw.unit,
      normal_range: raw.normal_range,
      status: raw.status,
      confidence: normalizeConfidence(raw.confidence, "medium"),
      simple_meaning: raw.simple_meaning ?? "",
    };
  }

  return {
    canonical_test_key: spec?.key || fallbackKey || "unknown_test",
    canonical_label: spec?.label || raw.name,
    canonical_value: num,
    canonical_unit: raw.unit,
    unit_converted: false,
    unit_compatible: false,
    raw_name: raw.name,
    raw_value: raw.value,
    raw_unit: raw.unit,
    normal_range: raw.normal_range,
    status: raw.status,
    confidence: normalizeConfidence(raw.confidence, "medium"),
    simple_meaning: raw.simple_meaning ?? "",
  };
}

export function deriveOverallTrafficLight(params: {
  metrics: Array<{ status?: string }>;
  hasDiagnosis?: boolean;
  riskLevel?: string | null;
}): "green" | "amber" | "red" {
  const abnormalCount = params.metrics.filter((m) => {
    const s = String(m.status ?? "").toUpperCase();
    return s === "HIGH" || s === "LOW";
  }).length;
  if (params.riskLevel === "high" || abnormalCount >= 3) return "red";
  if (params.riskLevel === "moderate" || abnormalCount >= 1 || params.hasDiagnosis) {
    return "amber";
  }
  return "green";
}

/**
 * Computes deterministic cross-date biomarker comparisons across multiple saved
 * report extractions (skipping `'rejected'` rows and incompatible units).
 */
export function computeBiomarkerTrends(
  extractions: Array<Record<string, unknown>>,
): BiomarkerTrendDiff[] {
  const valid = extractions
    .filter((r) => String(r.review_status ?? "confirmed").toLowerCase() !== "rejected")
    .map((r) => ({
      date: String(r.report_date ?? r.created_at ?? "").slice(0, 10),
      canonicalMetrics: Array.isArray(r.canonical_metrics)
        ? (r.canonical_metrics as Array<Record<string, unknown>>)
        : [],
      extractedMetrics: Array.isArray(r.extracted_metrics)
        ? (r.extracted_metrics as Array<Record<string, unknown>>)
        : [],
    }))
    .filter((r) => /^\d{4}-\d{2}-\d{2}$/.test(r.date))
    .sort((a, b) => b.date.localeCompare(a.date)); // newest first

  // Map canonical_key -> chronological list of compatible readings (newest first)
  const historyByKey = new Map<
    string,
    Array<{ date: string; canonicalValue: number; canonicalUnit: string; rawValue: string; label: string; spec: BiomarkerSpec }>
  >();

  for (const rep of valid) {
    const sourceList = rep.canonicalMetrics.length > 0
      ? rep.canonicalMetrics
      : rep.extractedMetrics.map((m) =>
          buildCanonicalMetric({
            name: String(m.name ?? m.test_name ?? ""),
            value: String(m.value ?? m.result ?? ""),
            unit: String(m.unit ?? ""),
            normal_range: String(m.normal_range ?? m.reference_range ?? ""),
            status: String(m.status ?? m.flag ?? "Normal"),
            confidence: String(m.confidence ?? "medium"),
            simple_meaning: String(m.simple_meaning ?? ""),
          }) as unknown as Record<string, unknown>,
        );

    const seenInThisReport = new Set<string>();
    for (const item of sourceList) {
      const key = String(item.canonical_test_key ?? "").trim();
      if (!key || key === "glucose_unspecified" || seenInThisReport.has(key)) continue;
      if (item.unit_compatible !== true) continue;
      const val = typeof item.canonical_value === "number"
        ? item.canonical_value
        : parseNumericMarker(item.canonical_value);
      const unit = String(item.canonical_unit ?? "").trim();
      const spec = resolveBiomarkerSpec(String(item.raw_name ?? item.canonical_label ?? key));
      if (!spec || val === null || !unit) continue;

      seenInThisReport.add(key);
      const list = historyByKey.get(key) ?? [];
      list.push({
        date: rep.date,
        canonicalValue: val,
        canonicalUnit: unit,
        rawValue: `${item.raw_value ?? val}${item.raw_unit ? ` ${item.raw_unit}` : ""}`.trim(),
        label: spec.label,
        spec,
      });
      historyByKey.set(key, list);
    }
  }

  const diffs: BiomarkerTrendDiff[] = [];
  for (const [key, series] of historyByKey.entries()) {
    if (series.length < 2) continue;
    const latest = series[0];
    // Pick the most recent reading with a strictly earlier date and matching canonical unit
    const prior = series.find(
      (s) => s.date < latest.date && s.canonicalUnit === latest.canonicalUnit,
    );
    if (!prior || prior.canonicalValue === 0) continue;

    const pctChange = roundSig(
      ((latest.canonicalValue - prior.canonicalValue) / Math.abs(prior.canonicalValue)) * 100,
      1,
    );
    const direction: "up" | "down" | "stable" =
      pctChange >= 3 ? "up" : pctChange <= -3 ? "down" : "stable";
    const worsened =
      (latest.spec.direction === "up_bad" && pctChange >= 8) ||
      (latest.spec.direction === "down_bad" && pctChange <= -8) ||
      (latest.spec.direction === "both_bad" && Math.abs(pctChange) >= 12);

    diffs.push({
      canonical_test_key: key,
      marker: latest.label,
      category: latest.spec.category,
      specialty: latest.spec.specialty,
      previous_date: prior.date,
      previous_value: `${prior.canonicalValue} ${prior.canonicalUnit}`,
      previous_canonical_value: prior.canonicalValue,
      current_date: latest.date,
      current_value: `${latest.canonicalValue} ${latest.canonicalUnit}`,
      current_canonical_value: latest.canonicalValue,
      unit: latest.canonicalUnit,
      pct_change: pctChange,
      direction,
      worsened,
      citation: `[${prior.date}: ${prior.canonicalValue} ${prior.canonicalUnit}] → [${latest.date}: ${latest.canonicalValue} ${latest.canonicalUnit}] (${pctChange >= 0 ? "+" : ""}${pctChange}%)`,
    });
  }

  return diffs.sort((a, b) => Number(b.worsened) - Number(a.worsened) || Math.abs(b.pct_change) - Math.abs(a.pct_change));
}
