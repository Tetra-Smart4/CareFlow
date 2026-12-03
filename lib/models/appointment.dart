class Appointment {
  final String id;
  final String patientName;
  final String doctorName;
  final String date;
  final String time;
  final String reason;
  final String status;
  final String? tokenNo;
  final String? qrToken;
  final String? patientId;
  final String? doctorId;
  final String? clinicId;

  const Appointment({
    required this.id,
    this.patientName = '',
    this.doctorName = '',
    required this.date,
    required this.time,
    this.reason = '',
    this.status = 'scheduled',
    this.tokenNo,
    this.qrToken,
    this.patientId,
    this.doctorId,
    this.clinicId,
  });

  factory Appointment.fromMap(Map<String, dynamic> map) {
    return Appointment(
      id: map['id']?.toString() ?? '',
      patientName: map['patient_name']?.toString() ??
          map['patients']?['full_name']?.toString() ??
          map['patients']?['profiles']?['full_name']?.toString() ??
          '',
      doctorName: map['doctor_name']?.toString() ??
          map['doctors']?['profiles']?['full_name']?.toString() ??
          '',
      date: map['appointment_date']?.toString() ?? map['date']?.toString() ?? '',
      time: map['appointment_time']?.toString() ?? map['time']?.toString() ?? '',
      reason: map['reason']?.toString() ?? map['chief_complaint']?.toString() ?? '',
      status: map['status']?.toString() ?? 'scheduled',
      tokenNo: map['token_no']?.toString(),
      qrToken: map['qr_token']?.toString(),
      patientId: map['patient_id']?.toString(),
      doctorId: map['doctor_id']?.toString(),
      clinicId: map['clinic_id']?.toString(),
    );
  }
}
