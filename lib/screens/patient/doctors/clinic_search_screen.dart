import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../repositories/clinic_repository.dart';

/// Launches Google Maps externally using coordinates or clinic/doctor address text.
Future<bool> launchClinicGoogleMaps({
  double? latitude,
  double? longitude,
  String? name,
  String? address,
  String? city,
  BuildContext? context,
  Future<void> Function(Uri uri)? customLauncherForTesting,
}) async {
  final uri = ClinicRepository.buildGoogleMapsUri(
    latitude: latitude,
    longitude: longitude,
    name: name,
    address: address,
    city: city,
  );
  if (customLauncherForTesting != null) {
    await customLauncherForTesting(uri);
    return true;
  }
  try {
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && context != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to open Google Maps on this device.')),
      );
    }
    return launched;
  } catch (_) {
    if (context != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to open Google Maps on this device.')),
      );
    }
    return false;
  }
}

class ClinicSearchScreen extends StatefulWidget {
  final List<Map<String, dynamic>>? initialClinicsForTesting;
  final bool skipInitialLoadForTesting;
  final Future<void> Function(Uri uri)? onLaunchMapsForTesting;
  final double? initialLatitudeForTesting;
  final double? initialLongitudeForTesting;

  const ClinicSearchScreen({
    super.key,
    this.initialClinicsForTesting,
    this.skipInitialLoadForTesting = false,
    this.onLaunchMapsForTesting,
    this.initialLatitudeForTesting,
    this.initialLongitudeForTesting,
  });

  @override
  State<ClinicSearchScreen> createState() => _ClinicSearchScreenState();
}

class _ClinicSearchScreenState extends State<ClinicSearchScreen> {
  final ClinicRepository _clinicRepo = ClinicRepository();
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _cityCtrl = TextEditingController();

  List<Map<String, dynamic>> _clinics = [];
  bool _isLoading = true;
  String? _error;
  bool _nearMeEnabled = false;
  bool _showCityFallback = false;
  double? _lat;
  double? _lng;

  @override
  void initState() {
    super.initState();
    _lat = widget.initialLatitudeForTesting;
    _lng = widget.initialLongitudeForTesting;
    if (_lat != null && _lng != null) {
      _nearMeEnabled = true;
    }
    if (widget.initialClinicsForTesting != null) {
      _clinics = _computeDistancesAndSort(widget.initialClinicsForTesting!);
      _isLoading = false;
    } else if (widget.skipInitialLoadForTesting) {
      _isLoading = false;
    } else {
      _initLocationAndLoad();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _cityCtrl.dispose();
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
            _nearMeEnabled = true;
          }
        }
      }
    } catch (_) {}
    await _loadClinics();
  }

  List<Map<String, dynamic>> _computeDistancesAndSort(
    List<Map<String, dynamic>> raw,
  ) {
    final enriched = raw.map((c) {
      final copy = Map<String, dynamic>.from(c);
      final cLat = (copy['latitude'] as num?)?.toDouble();
      final cLng = (copy['longitude'] as num?)?.toDouble();
      if (_lat != null && _lng != null && cLat != null && cLng != null) {
        copy['distance_km'] =
            ClinicRepository.haversineKm(_lat!, _lng!, cLat, cLng);
      }
      return copy;
    }).toList();
    return ClinicRepository.sortClinicsNearestFirst(
      enriched,
      preferredCity: _cityCtrl.text.trim(),
    );
  }

  Future<void> _loadClinics() async {
    if (widget.initialClinicsForTesting != null) {
      setState(() {
        _clinics = _computeDistancesAndSort(widget.initialClinicsForTesting!);
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final data = await _clinicRepo.discoverApprovedClinics(
        patientLatitude: _lat,
        patientLongitude: _lng,
        preferredCity: _cityCtrl.text.trim().isEmpty
            ? null
            : _cityCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _clinics = data;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _toggleNearMe() async {
    if (_nearMeEnabled) {
      setState(() {
        _nearMeEnabled = false;
        _lat = null;
        _lng = null;
      });
      await _loadClinics();
      return;
    }

    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (mounted) {
          setState(() => _showCityFallback = true);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location services are disabled. Filter by city instead.'),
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
          setState(() => _showCityFallback = true);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location permission denied. Enter your city to find clinics.'),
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
        _nearMeEnabled = true;
        _lat = pos.latitude;
        _lng = pos.longitude;
      });
      await _loadClinics();
    } catch (_) {
      if (mounted) {
        setState(() => _showCityFallback = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not read GPS location. Enter your city below.'),
          ),
        );
      }
    }
  }

  List<Map<String, dynamic>> get _filteredClinics {
    final q = _searchCtrl.text.trim().toLowerCase();
    final cityFilter = _cityCtrl.text.trim().toLowerCase();
    return _clinics.where((c) {
      final name = (c['name'] ?? c['clinic_name'] ?? '').toString().toLowerCase();
      final city = (c['city'] ?? '').toString().toLowerCase();
      final addr = (c['address'] ?? '').toString().toLowerCase();
      final specs = (c['specialties'] ?? c['clinic_type'] ?? '').toString().toLowerCase();
      if (cityFilter.isNotEmpty &&
          !city.contains(cityFilter) &&
          !addr.contains(cityFilter)) {
        return false;
      }
      if (q.isEmpty) return true;
      return name.contains(q) ||
          city.contains(q) ||
          addr.contains(q) ||
          specs.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredClinics;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Approved Clinics Nearby'),
        actions: [
          IconButton(
            onPressed: _isLoading ? null : _loadClinics,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh clinics',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadClinics,
        child: ListView(
          padding: const EdgeInsets.all(16),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search clinic name, area, specialty, or city',
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {});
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
                    key: const Key('clinic_near_me_chip'),
                    avatar: const Icon(Icons.near_me_rounded, size: 16),
                    label: Text(_nearMeEnabled ? 'Nearest First (GPS On)' : 'Near Me (GPS)'),
                    selected: _nearMeEnabled,
                    onSelected: (_) => _toggleNearMe(),
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    key: const Key('clinic_city_filter_chip'),
                    avatar: const Icon(Icons.location_city_outlined, size: 16),
                    label: Text(
                      _cityCtrl.text.trim().isEmpty
                          ? 'Filter by City'
                          : 'City: ${_cityCtrl.text.trim()}',
                    ),
                    onPressed: () =>
                        setState(() => _showCityFallback = !_showCityFallback),
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    avatar: const Icon(Icons.medical_services_outlined, size: 16),
                    label: const Text('Browse All Doctors'),
                    onPressed: () => Navigator.pushReplacementNamed(
                      context,
                      '/patient/doctors/search',
                    ),
                  ),
                ],
              ),
            ),
            if (_showCityFallback) ...[
              const SizedBox(height: 10),
              TextField(
                key: const Key('clinic_city_fallback_input'),
                controller: _cityCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.location_on_outlined),
                  hintText: 'Enter city or locality (e.g. Hyderabad, Bengaluru)',
                  suffixIcon: _cityCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _cityCtrl.clear();
                            setState(() {});
                          },
                        )
                      : null,
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 60),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Column(
                    children: [
                      const Icon(Icons.cloud_off, size: 48),
                      const SizedBox(height: 12),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _loadClinics,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Try Again'),
                      ),
                    ],
                  ),
                ),
              )
            else if (filtered.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 60),
                child: Column(
                  children: [
                    Icon(Icons.local_hospital_outlined, size: 52, color: Colors.grey),
                    SizedBox(height: 12),
                    Text(
                      'No approved clinics matched your search',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              )
            else ...[
              Text(
                '${filtered.length} approved clinic${filtered.length == 1 ? '' : 's'}',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              ...filtered.map(_buildClinicCard),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildClinicCard(Map<String, dynamic> clinic) {
    final clinicId = (clinic['id'] ?? clinic['clinic_id'] ?? '').toString();
    final name = (clinic['name'] ?? clinic['clinic_name'] ?? 'CareFlow Clinic').toString();
    final address = (clinic['address'] ?? '').toString();
    final city = (clinic['city'] ?? '').toString();
    final clinicType = (clinic['clinic_type'] ?? clinic['specialties'] ?? '').toString();
    final doctorCount = (clinic['doctor_count'] as num?)?.toInt() ?? 0;
    final dist = clinic['distance_km'];
    final rating = (clinic['rating'] as num?)?.toDouble() ?? 0.0;
    final cLat = (clinic['latitude'] as num?)?.toDouble();
    final cLng = (clinic['longitude'] as num?)?.toDouble();

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          Navigator.pushNamed(
            context,
            '/patient/clinics/detail',
            arguments: {
              ...clinic,
              'clinic_id': clinicId,
              if (_lat != null) 'patient_latitude': _lat,
              if (_lng != null) 'patient_longitude': _lng,
            },
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                    child: Icon(
                      Icons.local_hospital_rounded,
                      color: Theme.of(context).colorScheme.primary,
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
                                '★ ${rating.toStringAsFixed(1)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFD97706),
                                ),
                              ),
                          ],
                        ),
                        if (clinicType.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            clinicType,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        const SizedBox(height: 4),
                        Text(
                          [address, city].where((s) => s.isNotEmpty).join(', ').isEmpty
                              ? 'Verified Approved Clinic'
                              : [address, city].where((s) => s.isNotEmpty).join(', '),
                          style: const TextStyle(fontSize: 12.5, color: Colors.black87),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.verified_outlined, size: 15),
                    label: Text(
                      doctorCount > 0
                          ? '$doctorCount Doctor${doctorCount == 1 ? '' : 's'}'
                          : 'View Doctors',
                    ),
                  ),
                  if (dist != null)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.near_me_outlined, size: 15),
                      label: Text('$dist km away'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: Key('open_maps_clinic_$clinicId'),
                      onPressed: () => launchClinicGoogleMaps(
                        latitude: cLat,
                        longitude: cLng,
                        name: name,
                        address: address,
                        city: city,
                        context: context,
                        customLauncherForTesting: widget.onLaunchMapsForTesting,
                      ),
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: const Text(
                        'Google Maps',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      key: Key('view_clinic_doctors_$clinicId'),
                      onPressed: () {
                        Navigator.pushNamed(
                          context,
                          '/patient/clinics/detail',
                          arguments: {
                            ...clinic,
                            'clinic_id': clinicId,
                            if (_lat != null) 'patient_latitude': _lat,
                            if (_lng != null) 'patient_longitude': _lng,
                          },
                        );
                      },
                      icon: const Icon(Icons.medical_services_outlined, size: 18),
                      label: const Text(
                        'View Doctors',
                        overflow: TextOverflow.ellipsis,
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
}

class ClinicDetailsScreen extends StatefulWidget {
  final Map<String, dynamic>? clinicDataForTesting;
  final List<Map<String, dynamic>>? doctorsForTesting;
  final Future<void> Function(Uri uri)? onLaunchMapsForTesting;

  const ClinicDetailsScreen({
    super.key,
    this.clinicDataForTesting,
    this.doctorsForTesting,
    this.onLaunchMapsForTesting,
  });

  @override
  State<ClinicDetailsScreen> createState() => _ClinicDetailsScreenState();
}

class _ClinicDetailsScreenState extends State<ClinicDetailsScreen> {
  final ClinicRepository _clinicRepo = ClinicRepository();
  bool _initialized = false;
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _clinic = {};
  List<Map<String, dynamic>> _doctors = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    if (widget.clinicDataForTesting != null) {
      _clinic = Map<String, dynamic>.from(widget.clinicDataForTesting!);
      _doctors = List<Map<String, dynamic>>.from(widget.doctorsForTesting ?? const []);
      _loading = false;
      return;
    }

    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map<String, dynamic>) {
      _clinic = Map<String, dynamic>.from(args);
      final clinicId = (_clinic['clinic_id'] ?? _clinic['id'] ?? '').toString();
      if (_clinic['doctors'] is List && (_clinic['doctors'] as List).isNotEmpty) {
        _doctors = List<Map<String, dynamic>>.from(_clinic['doctors'] as List);
        _loading = false;
      } else if (clinicId.isNotEmpty) {
        _loadClinicAndDoctors(
          clinicId,
          patientLat: (_clinic['patient_latitude'] as num?)?.toDouble(),
          patientLng: (_clinic['patient_longitude'] as num?)?.toDouble(),
        );
      } else {
        _loading = false;
      }
    } else {
      _loading = false;
      _error = 'No clinic selected.';
    }
  }

  Future<void> _loadClinicAndDoctors(
    String clinicId, {
    double? patientLat,
    double? patientLng,
  }) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final details = await _clinicRepo.getApprovedClinicDetails(
        clinicId,
        patientLatitude: patientLat,
        patientLongitude: patientLng,
      );
      if (!mounted) return;
      if (details == null) {
        setState(() {
          _loading = false;
          _error = 'Clinic details could not be found.';
        });
        return;
      }
      setState(() {
        _clinic = details;
        _doctors = details['doctors'] is List
            ? List<Map<String, dynamic>>.from(details['doctors'] as List)
            : [];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  String _formatSlotsSummary(Map<String, dynamic> doc) {
    final slots = doc['schedule_slots'];
    if (slots is List && slots.isNotEmpty) {
      final parts = slots
          .whereType<Map>()
          .map((s) => '${s['day_name']}: ${s['start_time']} - ${s['end_time']}')
          .take(4)
          .toList();
      final extra = slots.length > 4 ? ' +${slots.length - 4} more days' : '';
      return '${parts.join(' • ')}$extra';
    }
    final days = doc['available_days'];
    if (days is List && days.isNotEmpty) {
      return days
          .map((d) => ClinicRepository.formatDayName(int.tryParse('$d') ?? 0))
          .join(', ');
    }
    return 'Mon - Sat • 9:00 AM - 5:00 PM';
  }

  void _openBooking(Map<String, dynamic> doctor) {
    final clinicId = (_clinic['clinic_id'] ?? _clinic['id'] ?? '').toString();
    final clinicName = (_clinic['name'] ?? _clinic['clinic_name'] ?? 'Clinic').toString();
    Navigator.pushNamed(
      context,
      '/patient/appointments/book',
      arguments: {
        ...doctor,
        'doctorId': doctor['id'] ?? doctor['doctor_id'],
        'doctorName': doctor['full_name'],
        'clinicId': clinicId,
        'clinic_id': clinicId,
        'clinicName': clinicName,
        'clinic_name': clinicName,
        if (doctor['approved_fee'] != null) 'approved_fee': doctor['approved_fee'],
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = (_clinic['name'] ?? _clinic['clinic_name'] ?? 'Clinic Details').toString();
    final address = (_clinic['address'] ?? '').toString();
    final city = (_clinic['city'] ?? '').toString();
    final phone = (_clinic['phone'] ?? '').toString();
    final clinicType = (_clinic['clinic_type'] ?? _clinic['specialties'] ?? '').toString();
    final dist = _clinic['distance_km'];
    final cLat = (_clinic['latitude'] as num?)?.toDouble();
    final cLng = (_clinic['longitude'] as num?)?.toDouble();

    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline, size: 48),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CircleAvatar(
                                  radius: 26,
                                  backgroundColor:
                                      Theme.of(context).colorScheme.primaryContainer,
                                  child: Icon(
                                    Icons.local_hospital_rounded,
                                    color: Theme.of(context).colorScheme.primary,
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
                                          fontSize: 19,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      if (clinicType.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          clinicType,
                                          style: TextStyle(
                                            color: Theme.of(context).colorScheme.primary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                      if (address.isNotEmpty || city.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          [address, city]
                                              .where((s) => s.isNotEmpty)
                                              .join(', '),
                                        ),
                                      ],
                                      if (phone.isNotEmpty) ...[
                                        const SizedBox(height: 3),
                                        Text('Phone: $phone'),
                                      ],
                                      if (dist != null) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          '$dist km from your location',
                                          style: const TextStyle(
                                            color: Color(0xFF15803D),
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                key: const Key('clinic_detail_open_maps_btn'),
                                onPressed: () => launchClinicGoogleMaps(
                                  latitude: cLat,
                                  longitude: cLng,
                                  name: name,
                                  address: address,
                                  city: city,
                                  context: context,
                                  customLauncherForTesting:
                                      widget.onLaunchMapsForTesting,
                                ),
                                icon: const Icon(Icons.map_outlined),
                                label: const Text('Open in Google Maps'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Doctors at this Clinic (${_doctors.length})',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 10),
                    if (_doctors.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(20),
                          child: Text(
                            'No doctors are listed at this clinic yet.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    else
                      ..._doctors.map((doc) {
                        final rawDocName = (doc['full_name'] ?? 'Doctor').toString();
                        final docName = rawDocName.toLowerCase().startsWith('dr.')
                            ? rawDocName
                            : 'Dr. $rawDocName';
                        final spec = (doc['specialization'] ?? 'General Physician').toString();
                        final qual = (doc['qualification'] ?? '').toString();
                        final fee = doc['approved_fee'] ?? doc['consultation_fee'];
                        final slotsText = _formatSlotsSummary(doc);
                        final docId = (doc['id'] ?? doc['doctor_id'] ?? '').toString();

                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const CircleAvatar(
                                      radius: 22,
                                      child: Icon(Icons.medical_services_outlined),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            docName,
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            [spec, if (qual.isNotEmpty) qual].join(' • '),
                                            style: const TextStyle(color: Colors.black54),
                                          ),
                                          if (fee != null) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              'Consultation Fee: ₹$fee',
                                              style: TextStyle(
                                                color: Theme.of(context).colorScheme.primary,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF0FDF4),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Icon(
                                        Icons.schedule_outlined,
                                        size: 16,
                                        color: Color(0xFF15803D),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          slotsText,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            color: Color(0xFF166534),
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    key: Key('clinic_doctor_book_$docId'),
                                    onPressed: () => _openBooking(doc),
                                    icon: const Icon(Icons.calendar_month_outlined),
                                    label: const Text('Book Appointment'),
                                  ),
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
