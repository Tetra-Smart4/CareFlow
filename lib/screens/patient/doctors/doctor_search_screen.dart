import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../services/doctor_service.dart';

class DoctorSearchScreen extends StatefulWidget {
  const DoctorSearchScreen({super.key});

  @override
  State<DoctorSearchScreen> createState() => _DoctorSearchScreenState();
}

class _DoctorSearchScreenState extends State<DoctorSearchScreen> {
  final TextEditingController controller = TextEditingController();
  final DoctorService doctorService = DoctorService();

  List<Map<String, dynamic>> doctors = [];
  String query = '';
  String specialtyFilter = 'All';
  bool nearMeEnabled = false;
  double? _lat;
  double? _lng;

  bool isLoading = true;
  String? errorMessage;

  @override
  void initState() {
    super.initState();
    _loadDoctors();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _toggleNearMe() async {
    if (nearMeEnabled) {
      setState(() {
        nearMeEnabled = false;
        _lat = null;
        _lng = null;
      });
      await _loadDoctors();
      return;
    }

    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Location services are disabled. Showing city/clinic matches instead.',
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
                'Location permission denied. Search by city name to find clinics.',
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
      await _loadDoctors();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not read GPS location. Try typing your city.'),
          ),
        );
      }
    }
  }

  Future<void> _loadDoctors() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final result = await doctorService.discoverApprovedDoctors(
        patientLatitude: _lat,
        patientLongitude: _lng,
      );

      if (!mounted) return;

      setState(() {
        doctors = result;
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

  List<String> get _specialtyOptions {
    final specs = <String>{'All'};
    for (final doc in doctors) {
      final s = doc['specialization']?.toString().trim() ?? '';
      if (s.isNotEmpty) specs.add(s);
    }
    return specs.toList();
  }

  List<Map<String, dynamic>> get filteredDoctors {
    final searchText = query.trim().toLowerCase();

    return doctors.where((doctor) {
      if (specialtyFilter != 'All') {
        final spec = (doctor['specialization'] ?? '').toString().toLowerCase();
        if (spec != specialtyFilter.toLowerCase()) return false;
      }

      if (searchText.isEmpty) return true;

      final name = (doctor['full_name'] ?? '').toString().toLowerCase();
      final spec = (doctor['specialization'] ?? '').toString().toLowerCase();
      final clinic = (doctor['clinic_name'] ?? '').toString().toLowerCase();
      final city = (doctor['clinic_city'] ?? '').toString().toLowerCase();
      final phone = (doctor['phone'] ?? '').toString().toLowerCase();

      return name.contains(searchText) ||
          spec.contains(searchText) ||
          clinic.contains(searchText) ||
          city.contains(searchText) ||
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
    final filtered = filteredDoctors;
    final specialties = _specialtyOptions;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Find Doctors & Clinics'),
        actions: [
          IconButton(
            onPressed: isLoading ? null : _loadDoctors,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh doctors',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadDoctors,
        child: ListView(
          padding: const EdgeInsets.all(16),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            TextField(
              controller: controller,
              onChanged: (value) {
                setState(() {
                  query = value;
                });
              },
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search doctor, clinic, specialty, or city',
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
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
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
                  ),
                  ...specialties.map((filter) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(filter),
                        selected: specialtyFilter == filter,
                        onSelected: (_) {
                          setState(() => specialtyFilter = filter);
                        },
                      ),
                    );
                  }),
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
            else if (filtered.isEmpty)
              _buildEmptyState()
            else ...[
              Text(
                '${filtered.length} doctor${filtered.length == 1 ? '' : 's'} available',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),

              ...filtered.map((doctor) => _buildDoctorCard(doctor)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDoctorCard(Map<String, dynamic> doctor) {
    final name = (doctor['full_name'] ?? 'Doctor').toString();
    final spec = (doctor['specialization'] ?? 'General Physician').toString();
    final clinicName = (doctor['clinic_name'] ?? '').toString();
    final clinicCity = (doctor['clinic_city'] ?? '').toString();
    final fee = doctor['approved_fee'] ?? doctor['consultation_fee'];
    final qual = (doctor['qualification'] ?? '').toString();
    final dist = doctor['distance_km'];
    final rating = (doctor['rating'] as num?)?.toDouble() ?? 0.0;
    final reviewCount = (doctor['review_count'] as num?)?.toInt() ?? 0;
    final availDays = doctor['available_days'] is List
        ? List<int>.from(doctor['available_days'] as List)
        : <int>[];
    const dayLabels = {
      1: 'Mon',
      2: 'Tue',
      3: 'Wed',
      4: 'Thu',
      5: 'Fri',
      6: 'Sat',
      7: 'Sun',
    };
    final availSummary = availDays.isNotEmpty
        ? availDays.map((d) => dayLabels[d] ?? '').where((s) => s.isNotEmpty).join(', ')
        : '';

    final subtitleParts = <String>[
      spec,
      if (qual.isNotEmpty) qual,
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        contentPadding: const EdgeInsets.all(12),
        leading: CircleAvatar(
          radius: 26,
          child: Text(
            _initials(name),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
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
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(subtitleParts.join(' • ')),
              if (clinicName.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  '${clinicCity.isNotEmpty ? '$clinicName, $clinicCity' : clinicName}'
                  '${dist != null ? ' • $dist km' : ''}',
                  style: const TextStyle(fontSize: 12.5),
                ),
              ],
              if (availSummary.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  'Slots open: $availSummary',
                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF15803D)),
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
        isThreeLine: true,
        onTap: () => Navigator.pushNamed(
          context,
          '/patient/doctors/detail',
          arguments: doctor,
        ),
        trailing: FilledButton(
          onPressed: () => _openBooking(doctor),
          child: const Text('Book'),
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
            'Unable to load doctors',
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
            onPressed: _loadDoctors,
            icon: const Icon(Icons.refresh),
            label: const Text('Try Again'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    final hasSearch = query.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 60, horizontal: 20),
      child: Column(
        children: [
          const Icon(Icons.person_search, size: 52),
          const SizedBox(height: 16),
          Text(
            hasSearch ? 'No doctors found' : 'No doctors available',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            hasSearch
                ? 'Try searching with a different doctor name.'
                : 'There are currently no doctors available in CareFlow.',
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
