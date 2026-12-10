import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../repositories/clinic_repository.dart';
import '../../../services/doctor_service.dart';
import 'clinic_search_screen.dart';

class DoctorSearchScreen extends StatefulWidget {
  final List<Map<String, dynamic>>? initialDoctorsForTesting;
  final List<Map<String, dynamic>>? initialClinicsForTesting;
  final String initialSelectedFilterForTesting;
  final bool skipInitialLoadForTesting;
  final Future<void> Function(Uri uri)? onLaunchMapsForTesting;
  final double? initialLatitudeForTesting;
  final double? initialLongitudeForTesting;

  const DoctorSearchScreen({
    super.key,
    this.initialDoctorsForTesting,
    this.initialClinicsForTesting,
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

      if (!mounted) return;

      setState(() {
        doctors = results[0];
        clinics = results[1];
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
