import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../repositories/medication_reminder_repository.dart';
import '../../services/careflow_ai_preferences.dart';
import '../../services/careflow_tts_service.dart';
import '../../services/notification_service.dart';

/// Compact Language (`EN` / `TE` / `HI`) + Reading Level (`Simple` / `Detailed`)
/// chip bar shared by AI Chat and AiReportSummaryScreen.
class CareFlowLanguageAndDetailBar extends StatelessWidget {
  const CareFlowLanguageAndDetailBar({
    super.key,
    required this.language,
    required this.detailLevel,
    required this.onLanguageChanged,
    required this.onDetailLevelChanged,
    this.compact = true,
  });

  final String language;
  final String detailLevel;
  final ValueChanged<String> onLanguageChanged;
  final ValueChanged<String> onDetailLevelChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final normLang = CareFlowAiPreferences.normalizeLanguage(language);
    final normDetail = CareFlowAiPreferences.normalizeDetailLevel(detailLevel);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 0,
        vertical: compact ? 6 : 2,
      ),
      child: Row(
        children: [
          for (final opt in CareFlowAiPreferences.languageOptions) ...[
            ChoiceChip(
              key: Key('ai_lang_chip_${opt['code']}'),
              label: Text(
                opt['label']!,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: normLang == opt['code']
                      ? Colors.white
                      : AppColors.textPrimary,
                ),
              ),
              selected: normLang == opt['code'],
              selectedColor: AppColors.primaryBlue,
              backgroundColor: Colors.white,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              side: BorderSide(
                color: normLang == opt['code']
                    ? AppColors.primaryBlue
                    : AppColors.border,
              ),
              onSelected: (_) => onLanguageChanged(opt['code']!),
            ),
            const SizedBox(width: 6),
          ],
          Container(
            width: 1,
            height: 20,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            color: AppColors.border,
          ),
          const SizedBox(width: 4),
          for (final opt in CareFlowAiPreferences.detailOptions) ...[
            ChoiceChip(
              key: Key('ai_detail_chip_${opt['code']}'),
              label: Text(
                opt['label']!,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: normDetail == opt['code']
                      ? Colors.white
                      : AppColors.textPrimary,
                ),
              ),
              selected: normDetail == opt['code'],
              selectedColor: const Color(0xFF4F46E5),
              backgroundColor: Colors.white,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              side: BorderSide(
                color: normDetail == opt['code']
                    ? const Color(0xFF4F46E5)
                    : AppColors.border,
              ),
              onSelected: (_) => onDetailLevelChanged(opt['code']!),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}

/// Listen / Stop button bound to `CareFlowTtsService.instance.activeIdNotifier`.
class CareFlowListenButton extends StatelessWidget {
  const CareFlowListenButton({
    super.key,
    required this.utteranceId,
    required this.text,
    this.languageCode = 'en',
    this.compact = true,
  });

  final String utteranceId;
  final String text;
  final String languageCode;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: CareFlowTtsService.instance.activeIdNotifier,
      builder: (context, activeId, _) {
        final isPlaying = activeId == utteranceId;
        return InkWell(
          key: Key('tts_btn_$utteranceId'),
          borderRadius: BorderRadius.circular(20),
          onTap: () async {
            final res = await CareFlowTtsService.instance.toggleSpeak(
              id: utteranceId,
              text: text,
              languageCode: languageCode,
            );
            if (res.fallbackMessage != null && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(res.fallbackMessage!),
                  duration: const Duration(seconds: 3),
                ),
              );
            }
          },
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 12,
              vertical: compact ? 4 : 7,
            ),
            decoration: BoxDecoration(
              color: isPlaying
                  ? const Color(0xFFFEE2E2)
                  : const Color(0xFFEEF2FF),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isPlaying
                    ? const Color(0xFFFCA5A5)
                    : const Color(0xFFC7D2FE),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isPlaying ? Icons.stop_rounded : Icons.volume_up_rounded,
                  size: compact ? 14 : 17,
                  color: isPlaying
                      ? const Color(0xFFB91C1C)
                      : const Color(0xFF4F46E5),
                ),
                const SizedBox(width: 4),
                Text(
                  isPlaying ? 'Stop' : 'Listen',
                  style: TextStyle(
                    fontSize: compact ? 11 : 12.5,
                    fontWeight: FontWeight.w700,
                    color: isPlaying
                        ? const Color(0xFFB91C1C)
                        : const Color(0xFF4F46E5),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Pre-filled confirmation sheet to save an extracted medicine draft into
/// `public.medication_reminders` (never auto-added without user confirmation!).
Future<bool> showAddMedicineDraftReminderSheet(
  BuildContext context, {
  required Map<String, dynamic> medicineDraft,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => _AddMedicineDraftReminderSheet(draft: medicineDraft),
  );
  return result == true;
}

class _AddMedicineDraftReminderSheet extends StatefulWidget {
  const _AddMedicineDraftReminderSheet({required this.draft});

  final Map<String, dynamic> draft;

  @override
  State<_AddMedicineDraftReminderSheet> createState() =>
      _AddMedicineDraftReminderSheetState();
}

class _AddMedicineDraftReminderSheetState
    extends State<_AddMedicineDraftReminderSheet> {
  final MedicationReminderRepository _repo = MedicationReminderRepository();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _dosageCtrl;
  late final TextEditingController _durationDaysCtrl;
  late String _mealInstruction;
  late List<String> _times;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final d = widget.draft;
    _nameCtrl = TextEditingController(text: (d['name'] ?? '').toString().trim());
    _dosageCtrl = TextEditingController(
      text: (d['dosage'] ?? '').toString().trim().isNotEmpty
          ? d['dosage'].toString().trim()
          : '1 tablet',
    );
    final rawDurDays = d['duration_days'];
    int parsedDays = 5;
    if (rawDurDays is num && rawDurDays > 0) {
      parsedDays = rawDurDays.round();
    } else {
      final match = RegExp(r'(\d+)').firstMatch((d['duration'] ?? '').toString());
      if (match != null) {
        parsedDays = int.tryParse(match.group(1)!) ?? 5;
      }
    }
    _durationDaysCtrl = TextEditingController(text: '$parsedDays');

    final foodRaw =
        '${d['food_timing'] ?? ''} ${d['timing'] ?? ''}'.toLowerCase();
    if (foodRaw.contains('before')) {
      _mealInstruction = 'Before food';
    } else if (foodRaw.contains('empty')) {
      _mealInstruction = 'Empty stomach';
    } else {
      _mealInstruction = 'After food';
    }

    final freqRaw = '${d['frequency'] ?? ''} ${d['timing'] ?? ''}'.toLowerCase();
    if (freqRaw.contains('1-1-1') ||
        freqRaw.contains('tid') ||
        freqRaw.contains('tds') ||
        freqRaw.contains('thrice')) {
      _times = ['08:30', '13:30', '20:30'];
    } else if (freqRaw.contains('1-0-1') ||
        freqRaw.contains('bd') ||
        freqRaw.contains('twice') ||
        (freqRaw.contains('morning') && freqRaw.contains('night'))) {
      _times = ['09:00', '21:00'];
    } else if (freqRaw.contains('0-0-1') || freqRaw.contains('night')) {
      _times = ['21:00'];
    } else {
      _times = ['09:00'];
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _dosageCtrl.dispose();
    _durationDaysCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAndAddTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 9, minute: 0),
    );
    if (picked == null) return;
    final hh = picked.hour.toString().padLeft(2, '0');
    final mm = picked.minute.toString().padLeft(2, '0');
    final formatted = '$hh:$mm';
    if (!_times.contains(formatted)) {
      setState(() {
        _times.add(formatted);
        _times.sort();
      });
    }
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Please enter a medicine name.');
      return;
    }
    if (_times.isEmpty) {
      setState(() => _error = 'Please choose at least one reminder time.');
      return;
    }

    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      setState(() => _error = 'Please sign in to save reminders.');
      return;
    }

    final days = int.tryParse(_durationDaysCtrl.text.trim());
    final now = DateTime.now();
    final startDate = DateTime(now.year, now.month, now.day);
    final endDate = (days != null && days > 0)
        ? startDate.add(Duration(days: days - 1))
        : null;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await _repo.createReminder(
        patientId: user.id,
        addedByUserId: user.id,
        source: 'patient',
        medicineName: name,
        dosage: _dosageCtrl.text.trim().isEmpty
            ? '1 tablet'
            : _dosageCtrl.text.trim(),
        mealInstruction: _mealInstruction,
        reminderTimes: _times,
        startDate: startDate,
        endDate: endDate,
      );
      await NotificationService.instance.syncAndRescheduleReminders(user.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save reminder: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Confirm Medicine Reminder',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              const Text(
                'Check the medicine name, dose, meal timing, and schedule against your paper prescription before saving.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFCA5A5)),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF991B1B),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Medicine Name *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _dosageCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Dosage',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _durationDaysCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Duration (days)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _mealInstruction,
                decoration: const InputDecoration(
                  labelText: 'Meal Instruction',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'After food', child: Text('After food')),
                  DropdownMenuItem(value: 'Before food', child: Text('Before food')),
                  DropdownMenuItem(value: 'Empty stomach', child: Text('Empty stomach')),
                ],
                onChanged: (val) {
                  if (val != null) setState(() => _mealInstruction = val);
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'Reminder Times',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final t in _times)
                    InputChip(
                      label: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
                      onDeleted: _times.length > 1
                          ? () => setState(() => _times.remove(t))
                          : null,
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.add_alarm_rounded, size: 16),
                    label: const Text('Add Time'),
                    onPressed: _pickAndAddTime,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('confirm_save_medicine_reminder_btn'),
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.alarm_add_rounded),
                label: Text(_saving ? 'Saving Reminder...' : 'Save Reminder'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
