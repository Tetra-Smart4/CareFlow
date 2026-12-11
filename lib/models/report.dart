class Report {
  final String id;
  final String patientId;
  final String? clinicId;
  final String? doctorId;
  final String? appointmentId;
  final String title;
  final String reportType;
  final String reportDate;
  final String? description;
  String fileUrl;
  final String? storagePath;
  final String? fileName;
  final String? fileSize;
  final String? mimeType;
  final String? extractionId;
  final String? consultationId;
  final String uploadedByRole;
  final String? uploadedByDoctorId;
  final String? doctorName;
  final String? conditionTag;
  final Map<String, dynamic> structuredData;
  final DateTime? createdAt;

  Report({
    required this.id,
    required this.patientId,
    this.clinicId,
    this.doctorId,
    this.appointmentId,
    required this.title,
    required this.reportType,
    required this.reportDate,
    this.description,
    required this.fileUrl,
    this.storagePath,
    this.fileName,
    this.fileSize,
    this.mimeType,
    this.extractionId,
    this.consultationId,
    this.uploadedByRole = 'patient',
    this.uploadedByDoctorId,
    this.doctorName,
    this.conditionTag,
    this.structuredData = const <String, dynamic>{},
    this.createdAt,
  });

  bool get isUploadedByDoctor =>
      uploadedByRole.toLowerCase() == 'doctor' ||
      (uploadedByDoctorId != null && uploadedByDoctorId!.isNotEmpty);

  factory Report.fromJson(Map<String, dynamic> json) {
    final rawDoctorId = json['uploaded_by_doctor_id']?.toString() ??
        json['doctor_id']?.toString();
    final rawRole = (json['uploaded_by_role'] ?? '').toString().trim();
    final resolvedRole = rawRole.isNotEmpty
        ? rawRole.toLowerCase()
        : (rawDoctorId != null && rawDoctorId.isNotEmpty ? 'doctor' : 'patient');
    final rawStruct = json['structured_data'] ?? json['extracted_data'];
    final structMap = rawStruct is Map
        ? Map<String, dynamic>.from(rawStruct)
        : <String, dynamic>{};

    return Report(
      id: (json['id'] ?? '').toString(),
      patientId: (json['patient_id'] ?? '').toString(),
      clinicId: json['clinic_id']?.toString(),
      doctorId: json['doctor_id']?.toString(),
      appointmentId: json['appointment_id']?.toString(),
      title: (json['title'] ?? 'Medical Report').toString(),
      reportType: (json['report_type'] ?? 'General Report').toString(),
      reportDate: (json['report_date'] ?? '').toString(),
      description: json['description']?.toString(),
      fileUrl: (json['file_url'] ?? '').toString(),
      storagePath: json['storage_path']?.toString(),
      fileName: json['file_name']?.toString(),
      fileSize: json['file_size']?.toString(),
      mimeType: json['mime_type']?.toString(),
      extractionId: json['extraction_id']?.toString(),
      consultationId: json['consultation_id']?.toString(),
      uploadedByRole: resolvedRole,
      uploadedByDoctorId: json['uploaded_by_doctor_id']?.toString() ??
          (resolvedRole == 'doctor' ? json['doctor_id']?.toString() : null),
      doctorName: json['doctor_name']?.toString(),
      conditionTag: json['condition_tag']?.toString(),
      structuredData: structMap,
      createdAt: json['created_at'] != null ? DateTime.tryParse(json['created_at'].toString()) : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'patient_id': patientId,
      if (clinicId != null) 'clinic_id': clinicId,
      if (doctorId != null) 'doctor_id': doctorId,
      if (appointmentId != null) 'appointment_id': appointmentId,
      'title': title,
      'report_type': reportType,
      'report_date': reportDate,
      if (description != null) 'description': description,
      'file_url': fileUrl,
      if (storagePath != null) 'storage_path': storagePath,
      if (fileName != null) 'file_name': fileName,
      if (fileSize != null) 'file_size': fileSize,
      if (mimeType != null) 'mime_type': mimeType,
      if (extractionId != null) 'extraction_id': extractionId,
      if (consultationId != null) 'consultation_id': consultationId,
      'uploaded_by_role': uploadedByRole,
      if (uploadedByDoctorId != null)
        'uploaded_by_doctor_id': uploadedByDoctorId,
      if (doctorName != null) 'doctor_name': doctorName,
      if (conditionTag != null) 'condition_tag': conditionTag,
      if (structuredData.isNotEmpty) 'structured_data': structuredData,
    };
  }
}
