import 'package:flutter/material.dart';

import '../../core/theme/color_tokens.dart';
import '../../models/medication_reminder.dart';

/// Shared doctor prescription control to add a prescribed medicine directly
/// into the patient's daily `medication_reminders` with `source = 'doctor'`.
class DoctorReminderTimingSection extends StatelessWidget {
  final bool addToReminders;
  final ValueChanged<bool> onToggleChanged;
  final List<String> selectedTimes; // 24-hour 'HH:mm'
  final ValueChanged<List<String>> onTimesChanged;
  final String mealInstruction;
  final ValueChanged<String> onMealInstructionChanged;
  final bool compact;

  const DoctorReminderTimingSection({
    super.key,
    required this.addToReminders,
    required this.onToggleChanged,
    required this.selectedTimes,
    required this.onTimesChanged,
    required this.mealInstruction,
    required this.onMealInstructionChanged,
    this.compact = false,
  });

  static const List<({String label, String hhmm})> presetTimes = [
    (label: 'Morning', hhmm: '09:00'),
    (label: 'Afternoon', hhmm: '14:00'),
    (label: 'Night', hhmm: '21:00'),
  ];

  static const List<String> mealOptions = [
    'Before food',
    'After food',
    'Empty stomach',
  ];

  Future<void> _pickCustomTime(BuildContext context) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 9, minute: 30),
    );
    if (picked == null) return;
    final hhmm =
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    if (!selectedTimes.contains(hhmm)) {
      final updated = [...selectedTimes, hhmm]..sort();
      onTimesChanged(updated);
    }
  }

  void _togglePreset(String hhmm) {
    final updated = List<String>.from(selectedTimes);
    if (updated.contains(hhmm)) {
      if (updated.length > 1) {
        updated.remove(hhmm);
      }
    } else {
      updated.add(hhmm);
    }
    updated.sort();
    onTimesChanged(updated);
  }

  @override
  Widget build(BuildContext context) {
    final customTimes = selectedTimes
        .where((t) => !presetTimes.any((p) => p.hhmm == t))
        .toList();

    return Material(
      key: const Key('doctor_reminder_timing_section'),
      color: addToReminders ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: addToReminders ? const Color(0xFF93C5FD) : ColorTokens.border,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(compact ? 10 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          SwitchListTile(
            key: const Key('doctor_add_to_reminders_toggle'),
            contentPadding: EdgeInsets.zero,
            dense: compact,
            activeThumbColor: ColorTokens.primaryBlue,
            title: Text(
              "Add to patient's medicine reminders",
              style: TextStyle(
                fontSize: compact ? 13 : 13.5,
                fontWeight: FontWeight.w800,
                color: ColorTokens.darkNavy,
              ),
            ),
            subtitle: const Text(
              'Creates offline daily alarms & missed-dose alerts automatically',
              style: TextStyle(fontSize: 11.5, color: ColorTokens.textSecondary),
            ),
            value: addToReminders,
            onChanged: onToggleChanged,
          ),
          if (addToReminders) ...[
            const SizedBox(height: 8),
            const Text(
              'Reminder Times',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ColorTokens.darkNavy,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final preset in presetTimes)
                  FilterChip(
                    key: Key('doctor_reminder_preset_${preset.label}'),
                    label: Text(
                      '${preset.label} (${MedicationReminder.formatTime12h(preset.hhmm)})',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: selectedTimes.contains(preset.hhmm)
                            ? Colors.white
                            : ColorTokens.darkNavy,
                      ),
                    ),
                    selected: selectedTimes.contains(preset.hhmm),
                    selectedColor: ColorTokens.primaryBlue,
                    checkmarkColor: Colors.white,
                    backgroundColor: Colors.white,
                    onSelected: (_) => _togglePreset(preset.hhmm),
                  ),
                for (final ct in customTimes)
                  InputChip(
                    label: Text(
                      MedicationReminder.formatTime12h(ct),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: ColorTokens.primaryBlue,
                      ),
                    ),
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: ColorTokens.primaryBlue),
                    onDeleted: selectedTimes.length > 1
                        ? () {
                            final updated = List<String>.from(selectedTimes)
                              ..remove(ct);
                            onTimesChanged(updated);
                          }
                        : null,
                  ),
                ActionChip(
                  key: const Key('doctor_reminder_add_custom_time_btn'),
                  avatar: const Icon(
                    Icons.add_alarm_rounded,
                    size: 16,
                    color: ColorTokens.primaryBlue,
                  ),
                  label: const Text(
                    'Custom Time',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: ColorTokens.primaryBlue,
                    ),
                  ),
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: ColorTokens.primaryBlue),
                  onPressed: () => _pickCustomTime(context),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Meal Instruction',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ColorTokens.darkNavy,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: mealOptions.map((option) {
                final selected = mealInstruction.trim().toLowerCase() ==
                    option.toLowerCase();
                return ChoiceChip(
                  key: Key('doctor_reminder_meal_$option'),
                  label: Text(
                    option,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.white : ColorTokens.darkNavy,
                    ),
                  ),
                  selected: selected,
                  selectedColor: ColorTokens.careGreen,
                  backgroundColor: Colors.white,
                  onSelected: (_) => onMealInstructionChanged(option),
                );
              }).toList(),
            ),
          ],
        ],
        ),
      ),
    );
  }
}
