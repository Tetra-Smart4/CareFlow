-- ============================================================================
-- CAREFLOW AI VISION EXTRACTION SCHEMA ENHANCEMENTS
-- Adds lab_name, summary, extracted_data on careflow_reports and
-- lab_name, raw_text, extracted_data on careflow_report_extractions
-- Version: 20261215000000 (strictly additive & idempotent)
-- ============================================================================

ALTER TABLE IF EXISTS public.careflow_reports
  ADD COLUMN IF NOT EXISTS lab_name TEXT,
  ADD COLUMN IF NOT EXISTS summary TEXT,
  ADD COLUMN IF NOT EXISTS extracted_data JSONB NOT NULL DEFAULT '{}'::jsonb;

ALTER TABLE IF EXISTS public.careflow_report_extractions
  ADD COLUMN IF NOT EXISTS lab_name TEXT,
  ADD COLUMN IF NOT EXISTS raw_text TEXT,
  ADD COLUMN IF NOT EXISTS extracted_data JSONB NOT NULL DEFAULT '{}'::jsonb;
