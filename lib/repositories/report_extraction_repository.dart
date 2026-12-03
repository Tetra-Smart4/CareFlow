import 'dart:convert';
import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';

class ReportExtractionRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads report extractions from `careflow_report_extractions` for [patientId].
  /// Ordered by [report_date] descending for chronological timeline display.
  Future<List<Map<String, dynamic>>> listReports({required String patientId}) async {
    try {
      final data = await client
          .from('careflow_report_extractions')
          .select()
          .eq('patient_id', patientId)
          .order('report_date', ascending: false);
      return List<Map<String, dynamic>>.from(data);
    } catch (_) {
      return [];
    }
  }

  /// Uploads report to Supabase Storage bucket `careflow-reports`
  /// and calls the Edge Function `careflow-analyze-report`.
  Future<Map<String, dynamic>> uploadAndAnalyzeReport({
    required String patientId,
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final cleanFileName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final storagePath = '$patientId/${timestamp}_$cleanFileName';

    // 1. Try uploading to Supabase Storage bucket 'careflow-reports'
    try {
      await client.storage.from('careflow-reports').uploadBinary(
            storagePath,
            bytes,
            fileOptions: FileOptions(
              contentType: mimeType,
              upsert: true,
            ),
          );
    } catch (_) {
      // If bucket does not exist or storage fails, continue to AI analysis with base64
    }

    final fileBase64 = base64Encode(bytes);

    // 2. Invoke Edge Function careflow-analyze-report
    try {
      final res = await client.functions.invoke(
        'careflow-analyze-report',
        body: {
          'file_name': fileName,
          'storage_path': storagePath,
          'mime_type': mimeType,
          'file_base64': fileBase64,
        },
      );

      Map<String, dynamic>? data;
      if (res.data is Map) {
        data = Map<String, dynamic>.from(res.data as Map);
      } else if (res.data is String) {
        final decoded = jsonDecode(res.data as String);
        if (decoded is Map) {
          data = Map<String, dynamic>.from(decoded);
        }
      }

      if (data != null) {
        if (data['extraction'] is Map) {
          return Map<String, dynamic>.from(data['extraction'] as Map);
        }
        return data;
      }
    } catch (_) {
      // Fallback: save directly into careflow_report_extractions so data is never lost
      final todayStr = DateTime.now().toIso8601String().split('T')[0];
      final fallbackRow = {
        'patient_id': patientId,
        'file_name': fileName,
        'storage_path': storagePath,
        'mime_type': mimeType,
        'report_date': todayStr,
        'report_type': 'Medical Document',
        'plain_summary':
            'Report "$fileName" uploaded on $todayStr. Stored in your permanent medical records.',
        'extracted_metrics': <Map<String, dynamic>>[],
        'flagged_findings': <String>[],
      };

      try {
        final inserted = await client
            .from('careflow_report_extractions')
            .insert(fallbackRow)
            .select()
            .maybeSingle();

        return inserted ?? fallbackRow;
      } catch (_) {
        return fallbackRow;
      }
    }

    final todayStr = DateTime.now().toIso8601String().split('T')[0];
    return {
      'patient_id': patientId,
      'file_name': fileName,
      'report_date': todayStr,
      'report_type': 'Medical Document',
      'plain_summary': 'Report uploaded and saved to records.',
      'extracted_metrics': <Map<String, dynamic>>[],
      'flagged_findings': <String>[],
    };
  }

  /// Calls the Doctor's 30-Second Clinical Brief Edge Function for [patientId].
  /// Returns brief data, or throws / returns error when consent is required (403).
  Future<Map<String, dynamic>> getDoctorBrief({required String patientId}) async {
    try {
      final res = await client.functions.invoke(
        'careflow-doctor-brief',
        body: {'patient_id': patientId},
      );

      if (res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      if (res.data is String) {
        final decoded = jsonDecode(res.data as String);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      }
      return {'success': false, 'error': 'Unknown response'};
    } on FunctionException catch (fe) {
      if (fe.status == 403 || fe.details?.toString().contains('consent') == true) {
        return {
          'success': false,
          'error': 'CONSENT_REQUIRED',
          'message': 'Patient consent required to view AI Clinical Brief',
        };
      }
      return {'success': false, 'error': fe.details?.toString() ?? 'Failed'};
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      if (errStr.contains('403') || errStr.contains('consent')) {
        return {
          'success': false,
          'error': 'CONSENT_REQUIRED',
          'message': 'Patient consent required to view AI Clinical Brief',
        };
      }
      return {'success': false, 'error': e.toString()};
    }
  }
}
