import 'package:flutter/material.dart';
import 'clinic_search_screen.dart';

class DoctorDetailsScreen extends StatelessWidget {
  const DoctorDetailsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;

    if (args == null || args.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Doctor Details')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.person_search_outlined, size: 56, color: Colors.grey),
                const SizedBox(height: 16),
                const Text(
                  'No Doctor Selected',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Please select a doctor from the doctor directory.',
                  style: TextStyle(color: Colors.grey),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: () => Navigator.pushReplacementNamed(context, '/patient/doctors/search'),
                  child: const Text('Find Doctors'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final rawName = args['full_name']?.toString() ?? args['name']?.toString() ?? 'Doctor';
    final name = rawName.toLowerCase().startsWith('dr.') ? rawName : 'Dr. $rawName';
    final specialization = args['specialization']?.toString().trim() ?? 'General Physician';
    final qualification = args['qualification']?.toString().trim() ?? '';
    final experience = args['experience'];
    final clinicId = args['clinic_id']?.toString().trim() ?? '';
    final clinicName = args['clinic_name']?.toString().trim() ?? '';
    final clinicCity = args['clinic_city']?.toString().trim() ?? '';
    final clinicAddress = args['clinic_address']?.toString().trim() ?? '';
    final cLat = (args['clinic_latitude'] as num?)?.toDouble();
    final cLng = (args['clinic_longitude'] as num?)?.toDouble();
    final distKm = args['distance_km'];
    final fee = args['approved_fee'] ?? args['consultation_fee'];
    final phone = args['phone']?.toString() ?? '';
    final gender = args['gender']?.toString() ?? '';
    final age = args['age']?.toString() ?? '';
    final bio = args['bio']?.toString().trim() ?? '';

    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 30,
                    child: Icon(Icons.medical_services_outlined, size: 30),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            specialization,
                            if (qualification.isNotEmpty) qualification,
                          ].join(' • '),
                          style: const TextStyle(color: Colors.grey),
                        ),
                        if (experience != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            '$experience years experience',
                            style: const TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (clinicName.isNotEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.local_hospital_outlined),
                title: Text(clinicName),
                subtitle: Text(
                  [
                    [clinicAddress, clinicCity].where((s) => s.isNotEmpty).join(', '),
                    if (distKm != null) '$distKm km away',
                  ].where((s) => s.isNotEmpty).join(' • '),
                ),
                trailing: IconButton(
                  tooltip: 'Open in Google Maps',
                  icon: const Icon(Icons.map_outlined),
                  onPressed: () => launchClinicGoogleMaps(
                    latitude: cLat,
                    longitude: cLng,
                    name: clinicName,
                    address: clinicAddress,
                    city: clinicCity,
                    context: context,
                  ),
                ),
                onTap: clinicId.isEmpty
                    ? null
                    : () => Navigator.pushNamed(
                          context,
                          '/patient/clinics/detail',
                          arguments: {
                            'id': clinicId,
                            'clinic_id': clinicId,
                            'name': clinicName,
                            'address': clinicAddress,
                            'city': clinicCity,
                            'latitude': cLat,
                            'longitude': cLng,
                            'distance_km': distKm,
                          },
                        ),
              ),
            ),
          if (fee != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.currency_rupee),
                title: const Text('Approved Consultation Fee'),
                subtitle: Text(
                  '₹$fee',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                ),
              ),
            ),
          if (phone.isNotEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.phone_outlined),
                title: const Text('Contact'),
                subtitle: Text(phone),
              ),
            ),
          if (gender.isNotEmpty || age.isNotEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('Profile'),
                subtitle: Text([
                  if (gender.isNotEmpty) gender,
                  if (age.isNotEmpty) '$age yrs',
                ].join(' • ')),
              ),
            ),
          if (bio.isNotEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.description_outlined),
                title: const Text('About'),
                subtitle: Text(bio),
              ),
            ),
          const SizedBox(height: 20),
          if (clinicName.isNotEmpty || clinicAddress.isNotEmpty || clinicCity.isNotEmpty) ...[
            OutlinedButton.icon(
              onPressed: () => launchClinicGoogleMaps(
                latitude: cLat,
                longitude: cLng,
                name: clinicName.isNotEmpty ? clinicName : name,
                address: clinicAddress,
                city: clinicCity,
                context: context,
              ),
              icon: const Icon(Icons.map_outlined),
              label: const Text('Open Clinic in Google Maps'),
            ),
            const SizedBox(height: 10),
          ],
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pushNamed(
                context,
                '/patient/appointments/book',
                arguments: args,
              );
            },
            icon: const Icon(Icons.calendar_month),
            label: const Text('Book Clinic Visit'),
          ),
        ],
      ),
    );
  }
}
