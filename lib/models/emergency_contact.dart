class EmergencyContact {
  final String id;
  final String patientId;
  final String name;
  final String relationship;
  final String phone;
  final String? phoneNormalized;
  final String? caretakerEmail;
  final String? linkedCaretakerUserId;
  final String? caretakerUserId;
  final String? patientRelationLabel;
  final bool notifyOnMissedDose;
  final DateTime? createdAt;

  const EmergencyContact({
    this.id = '',
    this.patientId = '',
    required this.name,
    required this.relationship,
    required this.phone,
    this.phoneNormalized,
    this.caretakerEmail,
    this.linkedCaretakerUserId,
    this.caretakerUserId,
    this.patientRelationLabel,
    this.notifyOnMissedDose = true,
    this.createdAt,
  });

  bool get isLinkedToCareFlowAccount =>
      (linkedCaretakerUserId != null && linkedCaretakerUserId!.isNotEmpty) ||
      (caretakerUserId != null && caretakerUserId!.isNotEmpty);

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
      phoneNormalized: json['phone_normalized']?.toString(),
      caretakerEmail: json['caretaker_email']?.toString(),
      linkedCaretakerUserId: json['linked_caretaker_user_id']?.toString(),
      caretakerUserId: json['caretaker_user_id']?.toString(),
      patientRelationLabel: json['patient_relation_label']?.toString(),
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
      if (phoneNormalized != null && phoneNormalized!.isNotEmpty)
        'phone_normalized': phoneNormalized,
      'relationship': relationship,
      if (caretakerEmail != null && caretakerEmail!.isNotEmpty)
        'caretaker_email': caretakerEmail,
      if (linkedCaretakerUserId != null && linkedCaretakerUserId!.isNotEmpty)
        'linked_caretaker_user_id': linkedCaretakerUserId,
      if (caretakerUserId != null && caretakerUserId!.isNotEmpty)
        'caretaker_user_id': caretakerUserId,
      if (patientRelationLabel != null && patientRelationLabel!.isNotEmpty)
        'patient_relation_label': patientRelationLabel,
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
    String? phoneNormalized,
    String? caretakerEmail,
    String? linkedCaretakerUserId,
    String? caretakerUserId,
    String? patientRelationLabel,
    bool? notifyOnMissedDose,
    DateTime? createdAt,
  }) {
    return EmergencyContact(
      id: id ?? this.id,
      patientId: patientId ?? this.patientId,
      name: name ?? this.name,
      relationship: relationship ?? this.relationship,
      phone: phone ?? this.phone,
      phoneNormalized: phoneNormalized ?? this.phoneNormalized,
      caretakerEmail: caretakerEmail ?? this.caretakerEmail,
      linkedCaretakerUserId:
          linkedCaretakerUserId ?? this.linkedCaretakerUserId,
      caretakerUserId: caretakerUserId ?? this.caretakerUserId,
      patientRelationLabel: patientRelationLabel ?? this.patientRelationLabel,
      notifyOnMissedDose: notifyOnMissedDose ?? this.notifyOnMissedDose,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
