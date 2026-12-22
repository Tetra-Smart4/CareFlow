import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/color_tokens.dart';

/// Compact live OPD status control for Doctor & Clinic dashboards.
/// Updating `doctors.is_available_now` / `opd_delay_minutes` or
/// `clinics.opd_delay_minutes` triggers Type 7 patient notifications automatically.
class LiveAvailabilityStatusCard extends StatefulWidget {
  final bool isDoctor;
  final String? entityId;

  const LiveAvailabilityStatusCard({
    super.key,
    required this.isDoctor,
    this.entityId,
  });

  @override
  State<LiveAvailabilityStatusCard> createState() =>
      _LiveAvailabilityStatusCardState();
}

class _LiveAvailabilityStatusCardState
    extends State<LiveAvailabilityStatusCard> {
  static const List<int> _delayOptions = [0, 15, 30, 45];

  bool _availableNow = false;
  int _delayMinutes = 0;
  bool _updating = false;
  bool _loaded = false;

  SupabaseClient? get _safeClient {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  String? get _resolvedId =>
      (widget.entityId != null && widget.entityId!.isNotEmpty)
          ? widget.entityId
          : _safeClient?.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  @override
  void didUpdateWidget(covariant LiveAvailabilityStatusCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entityId != widget.entityId) {
      _loadStatus();
    }
  }

  Future<void> _loadStatus() async {
    final client = _safeClient;
    final id = _resolvedId;
    if (client == null || id == null || id.isEmpty) {
      if (mounted) setState(() => _loaded = true);
      return;
    }

    try {
      if (widget.isDoctor) {
        final row = await client
            .from('doctors')
            .select('is_available_now, opd_delay_minutes')
            .eq('id', id)
            .maybeSingle();
        if (row != null && mounted) {
          setState(() {
            _availableNow = row['is_available_now'] == true;
            _delayMinutes = (row['opd_delay_minutes'] as num?)?.toInt() ?? 0;
          });
        }
      } else {
        final row = await client
            .from('clinics')
            .select('opd_delay_minutes')
            .eq('id', id)
            .maybeSingle();
        if (row != null && mounted) {
          setState(() {
            _delayMinutes = (row['opd_delay_minutes'] as num?)?.toInt() ?? 0;
          });
        }
      }
    } catch (_) {
      // Schema columns may not be pushed yet — stay gracefully usable.
    } finally {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _updateAvailability(bool value) async {
    final client = _safeClient;
    final id = _resolvedId;
    if (client == null || id == null || _updating) return;

    setState(() {
      _availableNow = value;
      _updating = true;
    });
    try {
      await client
          .from('doctors')
          .update({'is_available_now': value})
          .eq('id', id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              value
                  ? 'You are now live. Booked & following patients notified.'
                  : 'Availability paused.',
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _availableNow = !value);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update availability: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  Future<void> _updateDelay(int minutes) async {
    final client = _safeClient;
    final id = _resolvedId;
    if (client == null || id == null || _updating || _delayMinutes == minutes) {
      return;
    }

    final prev = _delayMinutes;
    setState(() {
      _delayMinutes = minutes;
      _updating = true;
    });
    try {
      await client
          .from(widget.isDoctor ? 'doctors' : 'clinics')
          .update({'opd_delay_minutes': minutes})
          .eq('id', id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              minutes == 0
                  ? 'OPD status set to on time.'
                  : 'Delay ($minutes min) shared with today\'s booked patients.',
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _delayMinutes = prev);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update OPD delay: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded && _safeClient == null) return const SizedBox.shrink();

    return Material(
      key: const Key('live_availability_status_card'),
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: ColorTokens.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.isDoctor)
              SwitchListTile(
                key: const Key('doctor_available_now_switch'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                activeThumbColor: ColorTokens.careGreen,
                title: Row(
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _availableNow
                            ? ColorTokens.careGreen
                            : ColorTokens.muted,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Flexible(
                      child: Text(
                        'Available Now',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: ColorTokens.darkNavy,
                        ),
                      ),
                    ),
                  ],
                ),
                subtitle: Text(
                  _availableNow
                      ? 'Patients know you are ready in clinic'
                      : 'Toggle on to alert today\'s patients & followers',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: ColorTokens.textSecondary,
                  ),
                ),
                value: _availableNow,
                onChanged: _updating ? null : _updateAvailability,
              ),
            if (!widget.isDoctor)
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 16,
                      color: ColorTokens.primaryBlue,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'Live OPD Delay Status',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: ColorTokens.darkNavy,
                      ),
                    ),
                  ],
                ),
              ),
            if (widget.isDoctor) const Divider(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.isDoctor)
                  const Padding(
                    padding: EdgeInsets.only(right: 4),
                    child: Text(
                      'Delay:',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: ColorTokens.textSecondary,
                      ),
                    ),
                  ),
                for (final mins in _delayOptions)
                  ChoiceChip(
                    key: Key('opd_delay_chip_$mins'),
                    label: Text(
                      mins == 0 ? 'On time' : '$mins min',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: _delayMinutes == mins
                            ? Colors.white
                            : ColorTokens.darkNavy,
                      ),
                    ),
                    selected: _delayMinutes == mins,
                    selectedColor: mins == 0
                        ? ColorTokens.careGreen
                        : ColorTokens.warning,
                    backgroundColor: ColorTokens.background,
                    visualDensity: VisualDensity.compact,
                    onSelected: _updating ? null : (_) => _updateDelay(mins),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
