import '../repositories/follow_up_repository.dart';

class FollowUpService {
  final FollowUpRepository repository = FollowUpRepository();

  Future<List<Map<String, dynamic>>> load({
    String? patientId,
    String? doctorId,
  }) =>
      repository.list(patientId: patientId, doctorId: doctorId);

  Future<Map<String, dynamic>> create(Map<String, dynamic> values) =>
      repository.create(values);
}
