import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/widgets/common/metric_tile.dart';

class HealthMetricsScreen extends StatefulWidget {
  const HealthMetricsScreen({super.key});

  @override
  State<HealthMetricsScreen> createState() => _HealthMetricsScreenState();
}

class _HealthMetricsScreenState extends State<HealthMetricsScreen> {
  bool _loading = true;
  Map<String, dynamic>? _vitals;

  @override
  void initState() {
    super.initState();
    _fetchVitals();
  }

  Future<void> _fetchVitals() async {
    setState(() => _loading = true);
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      try {
        final res = await Supabase.instance.client
            .from('careflow_consultation_vitals')
            .select()
            .eq('patient_id', user.id)
            .order('created_at', ascending: false)
            .limit(1);
        if (res.isNotEmpty && mounted) {
          setState(() => _vitals = Map<String, dynamic>.from(res.first));
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final weight = _vitals?['weight']?.toString() ?? '--';
    final hr = _vitals?['pulse_rate']?.toString() ?? _vitals?['heart_rate']?.toString() ?? '--';
    final glucose = _vitals?['blood_glucose']?.toString() ?? _vitals?['glucose']?.toString() ?? '--';
    final temp = _vitals?['temperature']?.toString() ?? '--';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Health Metrics'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetchVitals,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _vitals == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.monitor_heart_outlined,
                            size: 56, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'No Health Metrics Yet',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Vitals recorded during your consultations will appear here automatically.',
                          style: TextStyle(color: Colors.grey),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    MetricTile(
                      label: 'Weight',
                      value: weight,
                      unit: 'kg',
                      icon: Icons.monitor_weight_outlined,
                    ),
                    MetricTile(
                      label: 'Heart Rate',
                      value: hr,
                      unit: 'bpm',
                      icon: Icons.favorite_border,
                    ),
                    MetricTile(
                      label: 'Blood Glucose',
                      value: glucose,
                      unit: 'mg/dL',
                      icon: Icons.water_drop_outlined,
                    ),
                    MetricTile(
                      label: 'Temperature',
                      value: temp,
                      unit: '°F',
                      icon: Icons.thermostat_outlined,
                    ),
                  ],
                ),
    );
  }
}
