import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../repositories/doctor_consent_repository.dart';

class DoctorConsentScreen extends StatefulWidget {
  const DoctorConsentScreen({super.key});

  @override
  State<DoctorConsentScreen> createState() => _DoctorConsentScreenState();
}

class _DoctorConsentScreenState extends State<DoctorConsentScreen> {
  final DoctorConsentRepository _repo = DoctorConsentRepository();

  bool _loading = true;
  List<Map<String, dynamic>> _doctors = [];

  @override
  void initState() {
    super.initState();
    _fetchDoctors();
  }

  Future<void> _fetchDoctors() async {
    setState(() => _loading = true);
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      final list = await _repo.listDoctorsWithGrants(patientId: user.id);
      if (mounted) {
        setState(() {
          _doctors = list;
          _loading = false;
        });
      }
    } else {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleConsent(int index, bool newValue) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;

    final doc = _doctors[index];
    final docId = doc['doctor_id']?.toString() ?? '';
    final docName = doc['doctor_name']?.toString() ?? 'Doctor';

    setState(() {
      _doctors[index]['is_granted'] = newValue;
    });

    await _repo.setConsent(
      patientId: user.id,
      doctorId: docId,
      granted: newValue,
    );

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          newValue
              ? 'Access GRANTED to $docName. AI Clinical Brief is now UNLOCKED.'
              : 'Access REVOKED for $docName. AI Clinical Brief is now LOCKED (403).',
        ),
        backgroundColor: newValue ? AppColors.primaryGreen : Colors.orange.shade800,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Doctor Access & Consent'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _fetchDoctors,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Info Banner
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.primaryBlue.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: AppColors.lightBlue,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.verified_user_rounded,
                          size: 20,
                          color: AppColors.primaryBlue,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Patient Privacy & Consent Controls',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                                color: AppColors.primaryBlue,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Granting access unlocks your AI 30-Second Clinical Brief and past report timeline for that doctor. Revoking access locks the brief with a 403 consent requirement.',
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.35,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                const Text(
                  'Authorized Consulting Physicians',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),

                if (_doctors.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Center(
                      child: Text(
                        'No doctors registered or scheduled yet.',
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    ),
                  )
                else
                  ...List.generate(_doctors.length, (index) {
                    final doc = _doctors[index];
                    final name = doc['doctor_name'] ?? 'Doctor';
                    final spec = doc['specialization'] ?? 'Physician';
                    final isGranted = doc['is_granted'] == true;

                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      elevation: 0.5,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: isGranted
                              ? AppColors.primaryGreen.withValues(alpha: 0.3)
                              : AppColors.border,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: isGranted
                                  ? const Color(0xFFF0FDF4)
                                  : const Color(0xFFF1F5F9),
                              child: Icon(
                                Icons.person_rounded,
                                color: isGranted
                                    ? AppColors.primaryGreen
                                    : AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                    ),
                                  ),
                                  Text(
                                    spec,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isGranted
                                          ? const Color(0xFFF0FDF4)
                                          : const Color(0xFFFFFBEB),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      isGranted
                                          ? 'Access Granted • Brief Unlocked'
                                          : 'Access Revoked • Brief Locked',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: isGranted
                                            ? AppColors.primaryGreen
                                            : const Color(0xFFD97706),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              value: isGranted,
                              activeTrackColor: AppColors.primaryGreen,
                              onChanged: (val) => _toggleConsent(index, val),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
    );
  }
}
