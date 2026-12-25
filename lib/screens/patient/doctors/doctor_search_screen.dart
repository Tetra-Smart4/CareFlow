import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../services/doctor_service.dart';
import '../../../widgets/nextgen_preventive_widgets.dart';
import 'clinic_search_screen.dart';

class DoctorSearchScreen extends StatefulWidget {
  final List<Map<String, dynamic>>? initialDoctorsForTesting;
  final List<Map<String, dynamic>>? initialClinicsForTesting;
  final List<Map<String, dynamic>>? initialUpcomingVisitsForTesting;
  final List<Map<String, dynamic>>? initialPastVisitsForTesting;
  final String initialSelectedFilterForTesting;
  final bool skipInitialLoadForTesting;
  final Future<void> Function(Uri uri)? onLaunchMapsForTesting;
  final double? initialLatitudeForTesting;
  final double? initialLongitudeForTesting;

  const DoctorSearchScreen({
    super.key,
    this.initialDoctorsForTesting,
    this.initialClinicsForTesting,
    this.initialUpcomingVisitsForTesting,
    this.initialPastVisitsForTesting,
    this.initialSelectedFilterForTesting = 'doctors',
    this.skipInitialLoadForTesting = false,
    this.onLaunchMapsForTesting,
    this.initialLatitudeForTesting,
    this.initialLongitudeForTesting,
  });

  @override
  State<DoctorSearchScreen> createState() => _DoctorSearchScreenState();
}

class _DoctorSearchScreenState extends State<DoctorSearchScreen> {
  final TextEditingController controller = TextEditingController();
  final DoctorService doctorService = DoctorService();
  final ClinicRepository clinicRepository = ClinicRepository();

  List<Map<String, dynamic>> doctors = [];
  List<Map<String, dynamic>> clinics = [];
  List<Map<String, dynamic>> upcomingVisits = [];
  List<Map<String, dynamic>> pastVisits = [];
  String query = '';
  late String _selectedView; // 'doctors' or 'clinics'
  bool nearMeEnabled = false;
  double? _lat;
  double? _lng;

  bool isLoading = true;
  String? errorMessage;

  @override
  void initState() {
    super.initState();
    _selectedView =
        widget.initialSelectedFilterForTesting == 'clinics' ? 'clinics' : 'doctors';
    _lat = widget.initialLatitudeForTesting;
    _lng = widget.initialLongitudeForTesting;
    if (_lat != null && _lng != null) {
      nearMeEnabled = true;
    }
    if (widget.initialUpcomingVisitsForTesting != null) {
      upcomingVisits = List<Map<String, dynamic>>.from(
        widget.initialUpcomingVisitsForTesting!,
      );
    }
    if (widget.initialPastVisitsForTesting != null) {
      pastVisits = List<Map<String, dynamic>>.from(
        widget.initialPastVisitsForTesting!,
      );
    }

    if (widget.initialDoctorsForTesting != null ||
        widget.initialClinicsForTesting != null) {
      doctors = widget.initialDoctorsForTesting != null
          ? _applyLocalDistanceAndSort(widget.initialDoctorsForTesting!)
          : [];
      clinics = widget.initialClinicsForTesting != null
          ? _applyLocalClinicDistanceAndSort(widget.initialClinicsForTesting!)
          : [];
      isLoading = false;
    } else if (widget.skipInitialLoadForTesting) {
      isLoading = false;
    } else {
      _initLocationAndLoad();
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _initLocationAndLoad() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (enabled) {
        final perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.whileInUse ||
            perm == LocationPermission.always) {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: Duration(seconds: 4),
            ),
          );
          if (mounted) {
            _lat = pos.latitude;
            _lng = pos.longitude;
            nearMeEnabled = true;
          }
        }
      }
    } catch (_) {}
    await _loadAll();
  }

  List<Map<String, dynamic>> _applyLocalDistanceAndSort(
    List<Map<String, dynamic>> raw,
  ) {
    final approvedOnly = raw
        .where((d) {
          final st = (d['approval_status'] ?? d['status'] ?? 'approved')
              .toString()
              .toLowerCase();
          return st == 'approved' || st == 'active';
        })
        .toList();
    final enriched = approvedOnly.map((d) {
      final copy = Map<String, dynamic>.from(d);
      final cLat = (copy['clinic_latitude'] as num?)?.toDouble();
      final cLng = (copy['clinic_longitude'] as num?)?.toDouble();
      if (_lat != null && _lng != null && cLat != null && cLng != null) {
        copy['distance_km'] =
            ClinicRepository.haversineKm(_lat!, _lng!, cLat, cLng);
      }
      return copy;
    }).toList();
    return ClinicRepository.sortClinicsNearestFirst(enriched);
  }

  List<Map<String, dynamic>> _applyLocalClinicDistanceAndSort(
    List<Map<String, dynamic>> raw,
  ) {
    final approvedOnly = raw
        .where((c) =>
            (!c.containsKey('status') && !c.containsKey('is_approved')) ||
            ClinicRepository.isApprovedClinicMap(c))
        .toList();
    final enriched = approvedOnly.map((c) {
      final copy = Map<String, dynamic>.from(c);
      final cLat = (copy['latitude'] as num?)?.toDouble();
      final cLng = (copy['longitude'] as num?)?.toDouble();
      if (_lat != null && _lng != null && cLat != null && cLng != null) {
        copy['distance_km'] =
            ClinicRepository.haversineKm(_lat!, _lng!, cLat, cLng);
      }
      return copy;
    }).toList();
    return ClinicRepository.sortClinicsNearestFirst(enriched);
  }

  Future<void> _toggleNearMe() async {
    if (nearMeEnabled) {
      setState(() {
        nearMeEnabled = false;
        _lat = null;
        _lng = null;
      });
      await _loadAll();
      return;
    }

    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Location services are off. Search by city in the top search bar.',
              ),
            ),
          );
        }
        return;
      }

      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Location permission denied. Search by city in the top search bar.',
              ),
            ),
          );
        }
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 5),
        ),
      );
      if (!mounted) return;
      setState(() {
        nearMeEnabled = true;
        _lat = pos.latitude;
        _lng = pos.longitude;
      });
      await _loadAll();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not read GPS location. Search by city in the top search bar.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _loadAll() async {
    if (widget.initialDoctorsForTesting != null ||
        widget.initialClinicsForTesting != null) {
      setState(() {
        if (widget.initialDoctorsForTesting != null) {
          doctors = _applyLocalDistanceAndSort(widget.initialDoctorsForTesting!);
        }
        if (widget.initialClinicsForTesting != null) {
          clinics =
              _applyLocalClinicDistanceAndSort(widget.initialClinicsForTesting!);
        }
        isLoading = false;
      });
      return;
    }

    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final results = await Future.wait([
        doctorService.discoverApprovedDoctors(
          patientLatitude: _lat,
          patientLongitude: _lng,
        ),
        clinicRepository.discoverApprovedClinics(
          patientLatitude: _lat,
          patientLongitude: _lng,
        ),
      ]);

      final loadedUpcoming = <Map<String, dynamic>>[];
      final loadedPast = <Map<String, dynamic>>[];
      try {
        final client = Supabase.instance.client;
        final user = client.auth.currentUser;
        if (user != null) {
          final appts = await client
              .from('careflow_appointments')
              .select()
              .eq('patient_id', user.id)
              .order('appointment_date', ascending: false)
              .limit(30);
          for (final a in List<Map<String, dynamic>>.from(appts)) {
            final st = (a['status'] ?? '').toString().toLowerCase();
            if (st == 'completed' || st == 'visited') {
              loadedPast.add(a);
            } else if (st == 'confirmed' ||
                st == 'scheduled' ||
                st == 'checked_in' ||
                st == 'called' ||
                st == 'in_consultation' ||
                st == 'booked' ||
                st == 'pending') {
              loadedUpcoming.add(a);
            }
          }
          loadedUpcoming.sort(
            (a, b) => (a['appointment_date'] ?? '')
                .toString()
                .compareTo((b['appointment_date'] ?? '').toString()),
          );
        }
      } catch (_) {}

      if (!mounted) return;

      setState(() {
        doctors = results[0];
        clinics = results[1];
        if (widget.initialUpcomingVisitsForTesting == null) {
          upcomingVisits = loadedUpcoming;
        }
        if (widget.initialPastVisitsForTesting == null) {
          pastVisits = loadedPast;
        }
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
        errorMessage = error.toString();
      });
    }
  }

  List<Map<String, dynamic>> get filteredDoctors {
    final searchText = query.trim().toLowerCase();
    return doctors.where((doctor) {
      if (searchText.isEmpty) return true;

      final name = (doctor['full_name'] ?? '').toString().toLowerCase();
      final spec = (doctor['specialization'] ?? '').toString().toLowerCase();
      final qual = (doctor['qualification'] ?? '').toString().toLowerCase();
      final clinic = (doctor['clinic_name'] ?? '').toString().toLowerCase();
      final city = (doctor['clinic_city'] ?? '').toString().toLowerCase();
      final addr = (doctor['clinic_address'] ?? '').toString().toLowerCase();
      final bio = (doctor['bio'] ?? '').toString().toLowerCase();
      final phone = (doctor['phone'] ?? '').toString().toLowerCase();

      return name.contains(searchText) ||
          spec.contains(searchText) ||
          qual.contains(searchText) ||
          clinic.contains(searchText) ||
          city.contains(searchText) ||
          addr.contains(searchText) ||
          bio.contains(searchText) ||
          phone.contains(searchText);
    }).toList();
  }

  List<Map<String, dynamic>> get filteredClinics {
    final searchText = query.trim().toLowerCase();
    return clinics.where((clinic) {
      if (searchText.isEmpty) return true;

      final name = (clinic['name'] ?? clinic['clinic_name'] ?? '')
          .toString()
          .toLowerCase();
      final city = (clinic['city'] ?? '').toString().toLowerCase();
      final addr = (clinic['address'] ?? '').toString().toLowerCase();
      final specs = (clinic['specialties'] ?? clinic['clinic_type'] ?? '')
          .toString()
          .toLowerCase();
      final phone = (clinic['phone'] ?? '').toString().toLowerCase();

      return name.contains(searchText) ||
          city.contains(searchText) ||
          addr.contains(searchText) ||
          specs.contains(searchText) ||
          phone.contains(searchText);
    }).toList();
  }

  void _openBooking(Map<String, dynamic> doctor) {
    Navigator.pushNamed(
      context,
      '/patient/appointments/book',
      arguments: {
        ...doctor,
        'doctorId': doctor['id'],
        'doctorName': doctor['full_name'],
        if (doctor['clinic_id'] != null) 'clinicId': doctor['clinic_id'],
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isClinicsView = _selectedView == 'clinics';
    final shownDoctors = filteredDoctors;
    final shownClinics = filteredClinics;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Find Doctors & Clinics'),
        actions: [
          IconButton(
            onPressed: isLoading ? null : _loadAll,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadAll,
        child: ListView(
          padding: const EdgeInsets.all(16),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            TextField(
              key: const Key('discovery_search_field'),
              controller: controller,
              onChanged: (value) {
                setState(() {
                  query = value;
                });
              },
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search doctor, clinic, specialty, city, or symptom',
                suffixIcon: query.isNotEmpty
                    ? IconButton(
                        onPressed: () {
                          controller.clear();
                          setState(() {
                            query = '';
                          });
                        },
                        icon: const Icon(Icons.clear),
                      )
                    : null,
              ),
            ),

            const SizedBox(height: 10),

            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  FilterChip(
                    key: const Key('near_me_filter_chip'),
                    avatar: Icon(
                      Icons.near_me_rounded,
                      size: 16,
                      color: nearMeEnabled
                          ? Theme.of(context).colorScheme.onPrimaryContainer
                          : Theme.of(context).colorScheme.primary,
                    ),
                    label: const Text('Near Me'),
                    selected: nearMeEnabled,
                    onSelected: (_) => _toggleNearMe(),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    key: const Key('clinics_filter_chip'),
                    avatar: const Icon(Icons.local_hospital_outlined, size: 16),
                    label: const Text('Clinics'),
                    selected: isClinicsView,
                    onSelected: (_) => setState(() => _selectedView = 'clinics'),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    key: const Key('doctors_filter_chip'),
                    avatar: const Icon(Icons.medical_services_outlined, size: 16),
                    label: const Text('Doctors'),
                    selected: !isClinicsView,
                    onSelected: (_) => setState(() => _selectedView = 'doctors'),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 12),

            // Consolidated Doctors Hub actions: Check Symptoms (pre-booking, zero telemedicine)
            Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                key: const Key('doctors_check_symptoms_btn'),
                borderRadius: BorderRadius.circular(14),
                onTap: _openSymptomTriageSheet,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.primaryGreen.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.health_and_safety_outlined,
                        color: AppColors.primaryGreen,
                        size: 22,
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Check Symptoms Before Booking',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            Text(
                              'Find the right specialty & nearby clinic in person',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: AppColors.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ),

            const SizedBox(height: 12),
            _buildUpcomingVisitsCard(),
            const SizedBox(height: 12),
            _buildConsultationsAndPastVisitsCard(),
            const SizedBox(height: 16),

            if (isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 60),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (errorMessage != null)
              _buildErrorState()
            else if (isClinicsView) ...[
              if (shownClinics.isEmpty)
                _buildEmptyState(isClinics: true)
              else ...[
                Text(
                  '${shownClinics.length} approved clinic${shownClinics.length == 1 ? '' : 's'}',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                ...shownClinics.map(
                  (clinic) => ClinicDiscoveryCard(
                    clinic: clinic,
                    patientLatitude: _lat,
                    patientLongitude: _lng,
                    onLaunchMapsForTesting: widget.onLaunchMapsForTesting,
                  ),
                ),
              ],
            ] else ...[
              if (shownDoctors.isEmpty)
                _buildEmptyState(isClinics: false)
              else ...[
                Text(
                  '${shownDoctors.length} doctor${shownDoctors.length == 1 ? '' : 's'} available',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                ...shownDoctors.map((doctor) => _buildDoctorCard(doctor)),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDoctorCard(Map<String, dynamic> doctor) {
    final docId = (doctor['id'] ?? '').toString();
    final name = (doctor['full_name'] ?? 'Doctor').toString();
    final spec = (doctor['specialization'] ?? 'General Physician').toString();
    final clinicId = (doctor['clinic_id'] ?? '').toString();
    final clinicName = (doctor['clinic_name'] ?? '').toString();
    final clinicCity = (doctor['clinic_city'] ?? '').toString();
    final clinicAddress = (doctor['clinic_address'] ?? '').toString();
    final cLat = (doctor['clinic_latitude'] as num?)?.toDouble();
    final cLng = (doctor['clinic_longitude'] as num?)?.toDouble();
    final fee = doctor['approved_fee'] ?? doctor['consultation_fee'];
    final qual = (doctor['qualification'] ?? '').toString();
    final dist = doctor['distance_km'];
    final rating = (doctor['rating'] as num?)?.toDouble() ?? 0.0;
    final reviewCount = (doctor['review_count'] as num?)?.toInt() ?? 0;
    final availSummary = formatDoctorScheduleSummary(doctor);

    final subtitleParts = <String>[
      spec,
      if (qual.isNotEmpty) qual,
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.pushNamed(
          context,
          '/patient/doctors/detail',
          arguments: doctor,
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 26,
                    child: Text(
                      _initials(name),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                name,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (rating > 0)
                              Text(
                                '★ ${rating.toStringAsFixed(1)}${reviewCount > 0 ? ' ($reviewCount)' : ''}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFD97706),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(subtitleParts.join(' • ')),
                        if (clinicName.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          InkWell(
                            onTap: clinicId.isEmpty
                                ? null
                                : () => Navigator.pushNamed(
                                      context,
                                      '/patient/clinics/detail',
                                      arguments: {
                                        'id': clinicId,
                                        'clinic_id': clinicId,
                                        'name': clinicName,
                                        'city': clinicCity,
                                        'address': clinicAddress,
                                        'latitude': cLat,
                                        'longitude': cLng,
                                        'distance_km': dist,
                                      },
                                    ),
                            child: Text(
                              '${clinicCity.isNotEmpty ? '$clinicName, $clinicCity' : clinicName}'
                              '${dist != null ? ' • $dist km' : ''}',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        if (availSummary.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            availSummary,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF15803D),
                            ),
                          ),
                        ],
                        if (fee != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            'Consultation Fee: ₹$fee',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: Key('open_maps_doctor_$docId'),
                      onPressed: () => launchClinicGoogleMaps(
                        latitude: cLat,
                        longitude: cLng,
                        name: clinicName.isNotEmpty ? clinicName : name,
                        address: clinicAddress,
                        city: clinicCity,
                        context: context,
                        customLauncherForTesting: widget.onLaunchMapsForTesting,
                      ),
                      icon: const Icon(Icons.map_outlined, size: 17),
                      label: const Text(
                        'Google Maps',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      key: Key('book_doctor_$docId'),
                      onPressed: () => _openBooking(doctor),
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Book Appointment'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openSymptomTriageSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => const PreVisitSymptomTriageSheet(),
    );
  }

  Widget _buildUpcomingVisitsCard() {
    final total = upcomingVisits.length;
    return Container(
      key: const Key('doctors_upcoming_visits_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.event_available_rounded,
                color: AppColors.primaryBlue,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Upcoming Visits',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Container(
                key: const Key('doctors_upcoming_count_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: total > 0 ? AppColors.primaryBlue : AppColors.background,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$total',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: total > 0 ? Colors.white : AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (upcomingVisits.isEmpty)
            const Text(
              'No upcoming clinic visits yet. Pick a doctor or clinic below to book.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            )
          else
            ...upcomingVisits.take(3).map((v) {
              final doc = (v['doctor_name'] ?? 'Doctor').toString();
              final clinic = (v['clinic_name'] ?? 'CareFlow Clinic').toString();
              final date = (v['appointment_date'] ?? '').toString();
              final time = (v['time_slot'] ?? v['appointment_time'] ?? '').toString();
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.pushNamed(
                    context,
                    '/patient/appointments/detail',
                    arguments: v,
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F8FF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                doc,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                '$clinic • $date${time.isNotEmpty ? ' $time' : ''}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.qr_code_rounded,
                          size: 18,
                          color: AppColors.primaryBlue,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.pushNamed(context, '/patient/appointments'),
              child: const Text('View all visits'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConsultationsAndPastVisitsCard() {
    return Container(
      key: const Key('doctors_consultations_past_visits_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2FF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.history_edu_rounded,
              color: Color(0xFF4F46E5),
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Consultations & Past Visits',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  pastVisits.isEmpty
                      ? 'View past diagnoses, visits & prescriptions'
                      : '${pastVisits.length} completed visit${pastVisits.length == 1 ? '' : 's'} saved',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pushNamed(context, '/patient/consultations'),
            child: const Text('Open'),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 60, horizontal: 20),
      child: Column(
        children: [
          const Icon(Icons.cloud_off, size: 52),
          const SizedBox(height: 16),
          const Text(
            'Unable to load doctors & clinics',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            errorMessage ?? 'Something went wrong.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _loadAll,
            icon: const Icon(Icons.refresh),
            label: const Text('Try Again'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState({bool isClinics = false}) {
    final hasSearch = query.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 60, horizontal: 20),
      child: Column(
        children: [
          Icon(
            isClinics ? Icons.local_hospital_outlined : Icons.person_search,
            size: 52,
          ),
          const SizedBox(height: 16),
          Text(
            isClinics
                ? (hasSearch ? 'No approved clinics found' : 'No approved clinics available')
                : (hasSearch ? 'No doctors found' : 'No doctors available'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            hasSearch
                ? 'Try another doctor, clinic, specialty, city, or symptom.'
                : 'Only verified approved clinics and doctors are listed here.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  String _initials(String name) {
    final cleaned = name.trim();

    if (cleaned.isEmpty) {
      return 'D';
    }

    final words = cleaned.split(RegExp(r'\s+'));

    if (words.length == 1) {
      return words.first
          .substring(0, words.first.length >= 2 ? 2 : 1)
          .toUpperCase();
    }

    return '${words.first[0]}${words.last[0]}'.toUpperCase();
  }
}
