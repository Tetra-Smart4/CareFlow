class EmergencyContact {
  final String id;
  final String patientId;
  final String name;
  final String relationship;
  final String phone;
  final bool notifyOnMissedDose;
  final DateTime? createdAt;

  const EmergencyContact({
    this.id = '',
    this.patientId = '',
    required this.name,
    required this.relationship,
    required this.phone,
    this.notifyOnMissedDose = true,
    this.createdAt,
  });

  factory EmergencyContact.fromJson(Map<String, dynamic> json) {
    final rawCreated = json['created_at'] ?? json['createdAt'];
    DateTime? parsedCreated;
    if (rawCreated is DateTime) {
      parsedCreated = rawCreated;
    } else if (rawCreated != null) {
      parsedCreated = DateTime.tryParse(rawCreated.toString());
    }

    return EmergencyContact(
      id: (json['id'] ?? '').toString(),
      patientId: (json['patient_id'] ?? json['patientId'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      relationship: (json['relationship'] ?? '').toString(),
      phone: (json['phone'] ?? '').toString(),
      notifyOnMissedDose:
          (json['notify_on_missed_dose'] ?? json['notifyOnMissedDose']) != false,
      createdAt: parsedCreated,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id.isNotEmpty) 'id': id,
      if (patientId.isNotEmpty) 'patient_id': patientId,
      'name': name,
      'phone': phone,
      'relationship': relationship,
      'notify_on_missed_dose': notifyOnMissedDose,
      if (createdAt != null) 'created_at': createdAt!.toIso8601String(),
    };
  }

  EmergencyContact copyWith({
    String? id,
    String? patientId,
    String? name,
    String? relationship,
    String? phone,
    bool? notifyOnMissedDose,
    DateTime? createdAt,
  }) {
    return EmergencyContact(
      id: id ?? this.id,
      patientId: patientId ?? this.patientId,
      name: name ?? this.name,
      relationship: relationship ?? this.relationship,
      phone: phone ?? this.phone,
      notifyOnMissedDose: notifyOnMissedDose ?? this.notifyOnMissedDose,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
