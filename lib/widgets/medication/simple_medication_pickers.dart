import 'package:flutter/material.dart';

import '../../core/theme/color_tokens.dart';
import '../../models/medication_reminder.dart';

// ============================================================================
// CHILD-TO-ELDER-FRIENDLY MEDICATION PICKERS
// Mobile-first (360px width safe), zero overflows, large 48dp+ touch targets.
// ============================================================================

const List<String> _kMonthsShort = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _fmtDayMonth(DateTime dt, {bool includeYear = false}) {
  final day = dt.day.toString().padLeft(2, '0');
  final mon = _kMonthsShort[dt.month - 1];
  return includeYear ? '$day $mon ${dt.year}' : '$day $mon';
}

/// Formats the IST course preview e.g. `"5 Days • 25 Dec → 29 Dec 2026"`.
String formatDaysRangePreview({
  required int days,
  DateTime? startDate,
}) {
  final clamped = days.clamp(1, 180);
  final baseStart = startDate != null
      ? DateTime(startDate.year, startDate.month, startDate.day)
      : MedicationReminder.istToday();
  final end = baseStart.add(Duration(days: clamped - 1));
  final dayWord = clamped == 1 ? 'Day' : 'Days';
  final startStr = _fmtDayMonth(
    baseStart,
    includeYear: baseStart.year != end.year,
  );
  final endStr = _fmtDayMonth(end, includeYear: true);
  return '$clamped $dayWord \u2022 $startStr \u2192 $endStr';
}

/// 1) Big Up/Down (`▲` / `▼`) stepper + smooth draggable vertical wheel
///    for course duration (`1` to `180` days), live IST end-date preview,
///    and 1-tap jump chips (`3d`, `5d`, `7d`, `14d`, `30d`).
class SimpleDaysStepperWheel extends StatefulWidget {
  final int days;
  final ValueChanged<int> onChanged;
  final DateTime? startDate;
  final int minDays;
  final int maxDays;
  final String label;

  const SimpleDaysStepperWheel({
    super.key,
    required this.days,
    required this.onChanged,
    this.startDate,
    this.minDays = 1,
    this.maxDays = 180,
    this.label = 'How many days?',
  });

  @override
  State<SimpleDaysStepperWheel> createState() => _SimpleDaysStepperWheelState();
}

class _SimpleDaysStepperWheelState extends State<SimpleDaysStepperWheel> {
  static const List<int> _quickChips = [3, 5, 7, 14, 30];

  late FixedExtentScrollController _wheelCtrl;
  bool _programmaticScroll = false;

  int get _clampedDays => widget.days.clamp(widget.minDays, widget.maxDays);

  @override
  void initState() {
    super.initState();
    _wheelCtrl = FixedExtentScrollController(
      initialItem: _clampedDays - widget.minDays,
    );
  }

  @override
  void didUpdateWidget(covariant SimpleDaysStepperWheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final targetIdx = _clampedDays - widget.minDays;
    if (_wheelCtrl.hasClients && _wheelCtrl.selectedItem != targetIdx) {
      _programmaticScroll = true;
      _wheelCtrl.animateToItem(
        targetIdx,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      ).whenComplete(() {
        _programmaticScroll = false;
      });
    }
  }

  @override
  void dispose() {
    _wheelCtrl.dispose();
    super.dispose();
  }

  void _setDays(int next) {
    final clamped = next.clamp(widget.minDays, widget.maxDays);
    if (clamped == _clampedDays) return;
    final targetIdx = clamped - widget.minDays;
    if (_wheelCtrl.hasClients) {
      _programmaticScroll = true;
      _wheelCtrl
          .animateToItem(
            targetIdx,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            _programmaticScroll = false;
          });
    }
    widget.onChanged(clamped);
  }

  @override
  Widget build(BuildContext context) {
    final current = _clampedDays;
    final itemCount = widget.maxDays - widget.minDays + 1;
    final preview = formatDaysRangePreview(
      days: current,
      startDate: widget.startDate,
    );

    return Container(
      key: const Key('simple_days_stepper_wheel'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ColorTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.date_range_rounded,
                size: 18,
                color: ColorTokens.primaryBlue,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.label,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.darkNavy,
                  ),
                ),
              ),
              const Text(
                'Tap or scroll',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: ColorTokens.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _StepperArrowButton(
                key: const Key('days_decrement_btn'),
                icon: Icons.keyboard_arrow_down_rounded,
                tooltip: 'Decrease days',
                enabled: current > widget.minDays,
                onPressed: () => _setDays(current - 1),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 108,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        height: 40,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: ColorTokens.primaryBlue.withValues(alpha: 0.4),
                          ),
                        ),
                      ),
                      ListWheelScrollView.useDelegate(
                        key: const Key('days_wheel_scroll_view'),
                        controller: _wheelCtrl,
                        itemExtent: 38,
                        diameterRatio: 1.4,
                        perspective: 0.004,
                        physics: const FixedExtentScrollPhysics(),
                        onSelectedItemChanged: (idx) {
                          if (_programmaticScroll) return;
                          final val = widget.minDays + idx;
                          if (val != _clampedDays) {
                            widget.onChanged(val);
                          }
                        },
                        childDelegate: ListWheelChildBuilderDelegate(
                          childCount: itemCount,
                          builder: (_, idx) {
                            final val = widget.minDays + idx;
                            final isSelected = val == current;
                            return Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  val == 1 ? '1 Day' : '$val Days',
                                  style: TextStyle(
                                    fontSize: isSelected ? 20 : 15,
                                    fontWeight: isSelected
                                        ? FontWeight.w900
                                        : FontWeight.w600,
                                    color: isSelected
                                        ? ColorTokens.primaryBlue
                                        : ColorTokens.textSecondary,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _StepperArrowButton(
                key: const Key('days_increment_btn'),
                icon: Icons.keyboard_arrow_up_rounded,
                tooltip: 'Increase days',
                enabled: current < widget.maxDays,
                onPressed: () => _setDays(current + 1),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            key: const Key('days_ist_preview'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFBBF7D0)),
            ),
            child: Text(
              preview,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF166534),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: _quickChips.map((preset) {
              final selected = current == preset;
              return ChoiceChip(
                key: Key('days_chip_${preset}d'),
                label: Text(
                  '${preset}d',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: selected ? Colors.white : ColorTokens.darkNavy,
                  ),
                ),
                selected: selected,
                selectedColor: ColorTokens.primaryBlue,
                backgroundColor: const Color(0xFFF8FAFC),
                visualDensity: VisualDensity.compact,
                onSelected: (_) => _setDays(preset),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

/// 2) Friendly `-` / `+` dose quantity stepper supporting `0.5` or `1`
///    increments (`½`, `1`, `1½`, `2`, ...) and unit selector pills.
class SimpleDoseQuantityStepper extends StatelessWidget {
  final double quantity;
  final String unit;
  final double step;
  final ValueChanged<double> onQuantityChanged;
  final ValueChanged<String> onUnitChanged;
  final ValueChanged<double>? onStepChanged;

  static const List<String> units = [
    'tablet',
    'capsule',
    'ml',
    'drops',
    'puff',
  ];

  const SimpleDoseQuantityStepper({
    super.key,
    required this.quantity,
    required this.unit,
    this.step = 0.5,
    required this.onQuantityChanged,
    required this.onUnitChanged,
    this.onStepChanged,
  });

  /// Formats decimal dose quantities into elder-friendly fractions (`½`, `1½`).
  static String formatQuantity(double qty) {
    final rounded = (qty * 2).round() / 2;
    final whole = rounded.floor();
    final hasHalf = (rounded - whole).abs() >= 0.4;
    if (whole == 0 && hasHalf) return '½';
    if (hasHalf) return '$whole½';
    return '$whole';
  }

  /// Combines quantity + unit cleanly, e.g., `'1 tablet'`, `'1½ tablets'`, `'5 ml'`.
  static String formatDoseSummary(double qty, String unit) {
    final qStr = formatQuantity(qty);
    final cleanUnit = unit.trim().toLowerCase();
    if (cleanUnit == 'ml' || cleanUnit == 'drops') {
      return '$qStr $cleanUnit';
    }
    final isPlural = qty > 1.01;
    final word = isPlural ? '${cleanUnit}s' : cleanUnit;
    return '$qStr $word';
  }

  /// Parses an existing dosage string like `"1.5 tablets"`, `"½ tablet"`, or `"5 ml"`.
  static ({double quantity, String unit}) parseDoseText(String raw) {
    final text = raw.trim().toLowerCase();
    if (text.isEmpty) return (quantity: 1.0, unit: 'tablet');

    double qty = 1.0;
    if (text.startsWith('½')) {
      qty = 0.5;
    } else {
      final fracMatch = RegExp(r'^(\d+)\s*½').firstMatch(text);
      if (fracMatch != null) {
        qty = (int.tryParse(fracMatch.group(1)!) ?? 1) + 0.5;
      } else {
        final numMatch = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(text);
        if (numMatch != null) {
          final parsed = double.tryParse(numMatch.group(1)!);
          if (parsed != null && parsed >= 0.5 && parsed <= 100) {
            qty = parsed;
          }
        }
      }
    }

    String unit = 'tablet';
    if (text.contains('cap')) {
      unit = 'capsule';
    } else if (text.contains('ml') || text.contains('syrup')) {
      unit = 'ml';
    } else if (text.contains('drop')) {
      unit = 'drops';
    } else if (text.contains('puff') || text.contains('inhaler')) {
      unit = 'puff';
    }

    return (quantity: qty, unit: unit);
  }

  @override
  Widget build(BuildContext context) {
    final minQty = step >= 1 ? 1.0 : 0.5;
    final displayText = formatDoseSummary(quantity, unit);

    return Container(
      key: const Key('simple_dose_quantity_stepper'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ColorTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.medication_liquid_rounded,
                size: 18,
                color: ColorTokens.primaryBlue,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'How much each time?',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.darkNavy,
                  ),
                ),
              ),
              if (onStepChanged != null)
                ChoiceChip(
                  key: const Key('dose_step_mode_toggle'),
                  label: Text(
                    step < 1 ? 'Step: ½' : 'Step: 1',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  selected: step < 1,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onStepChanged!(step < 1 ? 1.0 : 0.5),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _StepperArrowButton(
                key: const Key('dose_decrement_btn'),
                icon: Icons.remove_rounded,
                tooltip: 'Decrease dose',
                enabled: quantity > minQty + 0.001,
                onPressed: () {
                  final next = (quantity - step).clamp(minQty, 100.0);
                  onQuantityChanged(((next * 2).round()) / 2);
                },
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: ColorTokens.primaryBlue.withValues(alpha: 0.35),
                    ),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        displayText,
                        key: const Key('dose_quantity_display'),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: ColorTokens.primaryBlue,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _StepperArrowButton(
                key: const Key('dose_increment_btn'),
                icon: Icons.add_rounded,
                tooltip: 'Increase dose',
                enabled: quantity < 100.0,
                onPressed: () {
                  final next = (quantity + step).clamp(minQty, 100.0);
                  onQuantityChanged(((next * 2).round()) / 2);
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: units.map((u) {
              final selected = unit.toLowerCase() == u;
              return ChoiceChip(
                key: Key('dose_unit_chip_$u'),
                label: Text(
                  u,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : ColorTokens.darkNavy,
                  ),
                ),
                selected: selected,
                selectedColor: ColorTokens.primaryBlue,
                backgroundColor: const Color(0xFFF8FAFC),
                visualDensity: VisualDensity.compact,
                onSelected: (_) => onUnitChanged(u),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

/// 3) Clear Hour (`01`–`12`) + Minute (`00`, `05`, ..., `55` or 1-min step)
///    draggable wheels paired with Up/Down arrow buttons and a prominent
///    `AM` / `PM` toggle pill.
class SimpleAmPmTimeWheel extends StatefulWidget {
  final String timeHhmm;
  final ValueChanged<String> onChanged;
  final bool initialFiveMinuteStep;

  const SimpleAmPmTimeWheel({
    super.key,
    required this.timeHhmm,
    required this.onChanged,
    this.initialFiveMinuteStep = true,
  });

  /// Returns plain-English time-of-day label (`Morning`, `Afternoon`, `Evening`, `Night`).
  static String dayPartForHour24(int hour24) {
    if (hour24 >= 5 && hour24 < 12) return 'Morning';
    if (hour24 >= 12 && hour24 < 17) return 'Afternoon';
    if (hour24 >= 17 && hour24 < 20) return 'Evening';
    return 'Night';
  }

  /// Formats 24h `HH:mm` as `"09:00 PM • Night"`.
  static String formatSummary(String hhmm) {
    final parsed = MedicationReminder.parseHhmm(hhmm);
    final label12 = MedicationReminder.formatTime12h(hhmm, padHour: true);
    final part = dayPartForHour24(parsed.hour);
    return '$label12 \u2022 $part';
  }

  @override
  State<SimpleAmPmTimeWheel> createState() => _SimpleAmPmTimeWheelState();
}

class _SimpleAmPmTimeWheelState extends State<SimpleAmPmTimeWheel> {
  late int _hour12; // 1..12
  late int _minute; // 0..59
  late bool _isPm;
  late bool _fiveMinStep;

  late FixedExtentScrollController _hourCtrl;
  late FixedExtentScrollController _minCtrl;
  bool _programmatic = false;

  List<int> get _minuteValues => _fiveMinStep
      ? const [0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55]
      : List<int>.generate(60, (i) => i);

  @override
  void initState() {
    super.initState();
    _fiveMinStep = widget.initialFiveMinuteStep;
    _syncFromHhmm(widget.timeHhmm);
    if (_fiveMinStep && _minute % 5 != 0) {
      _fiveMinStep = false;
    }
    _hourCtrl = FixedExtentScrollController(initialItem: _hour12 - 1);
    final minIdx = _minuteValues.indexOf(_minute);
    _minCtrl = FixedExtentScrollController(initialItem: minIdx >= 0 ? minIdx : 0);
  }

  void _syncFromHhmm(String hhmm) {
    final parsed = MedicationReminder.parseHhmm(hhmm);
    _isPm = parsed.hour >= 12;
    _hour12 = parsed.hour == 0
        ? 12
        : (parsed.hour > 12 ? parsed.hour - 12 : parsed.hour);
    _minute = parsed.minute;
  }

  @override
  void didUpdateWidget(covariant SimpleAmPmTimeWheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.timeHhmm != widget.timeHhmm) {
      _syncFromHhmm(widget.timeHhmm);
      if (_fiveMinStep && _minute % 5 != 0) {
        _fiveMinStep = false;
      }
      _animateControllers();
    }
  }

  void _animateControllers() {
    _programmatic = true;
    final hIdx = (_hour12 - 1).clamp(0, 11);
    final mValues = _minuteValues;
    final mIdx = mValues.indexOf(_minute).clamp(0, mValues.length - 1);
    Future.wait([
      if (_hourCtrl.hasClients && _hourCtrl.selectedItem != hIdx)
        _hourCtrl.animateToItem(
          hIdx,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        ),
      if (_minCtrl.hasClients && _minCtrl.selectedItem != mIdx)
        _minCtrl.animateToItem(
          mIdx,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        ),
    ]).whenComplete(() {
      _programmatic = false;
    });
  }

  @override
  void dispose() {
    _hourCtrl.dispose();
    _minCtrl.dispose();
    super.dispose();
  }

  String get _currentHhmm {
    int h24;
    if (_isPm) {
      h24 = _hour12 == 12 ? 12 : _hour12 + 12;
    } else {
      h24 = _hour12 == 12 ? 0 : _hour12;
    }
    return '${h24.toString().padLeft(2, '0')}:${_minute.toString().padLeft(2, '0')}';
  }

  void _emit() {
    widget.onChanged(_currentHhmm);
  }

  void _stepHour(int delta) {
    setState(() {
      _hour12 = ((_hour12 - 1 + delta) % 12 + 12) % 12 + 1;
    });
    _animateControllers();
    _emit();
  }

  void _stepMinute(int delta) {
    final values = _minuteValues;
    final idx = values.indexOf(_minute);
    final currentIdx = idx >= 0 ? idx : 0;
    final nextIdx = (currentIdx + delta) % values.length;
    setState(() {
      _minute = values[nextIdx < 0 ? nextIdx + values.length : nextIdx];
    });
    _animateControllers();
    _emit();
  }

  void _toggleAmPm(bool pm) {
    if (_isPm == pm) return;
    setState(() => _isPm = pm);
    _emit();
  }

  void _toggleMinutePrecision() {
    setState(() {
      _fiveMinStep = !_fiveMinStep;
      if (_fiveMinStep) {
        _minute = ((_minute / 5).round() * 5) % 60;
      }
      _minCtrl.dispose();
      final idx = _minuteValues.indexOf(_minute);
      _minCtrl = FixedExtentScrollController(initialItem: idx >= 0 ? idx : 0);
    });
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final mValues = _minuteValues;
    final summary = SimpleAmPmTimeWheel.formatSummary(_currentHhmm);

    return Container(
      key: const Key('simple_am_pm_time_wheel'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ColorTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.alarm_rounded,
                size: 18,
                color: ColorTokens.primaryBlue,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Pick Time',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.darkNavy,
                  ),
                ),
              ),
              TextButton(
                key: const Key('time_minute_step_toggle'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _toggleMinutePrecision,
                child: Text(
                  _fiveMinStep ? '5-min step' : '1-min step',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Hour column (Up arrow -> Wheel -> Down arrow)
              Expanded(
                child: Column(
                  children: [
                    _CompactArrowButton(
                      key: const Key('time_hour_up_btn'),
                      icon: Icons.keyboard_arrow_up_rounded,
                      tooltip: 'Increase hour',
                      onPressed: () => _stepHour(1),
                    ),
                    const SizedBox(height: 4),
                    _WheelBox(
                      wheelKey: const Key('time_hour_wheel'),
                      controller: _hourCtrl,
                      itemCount: 12,
                      labelBuilder: (i) => (i + 1).toString().padLeft(2, '0'),
                      selectedIndex: _hour12 - 1,
                      onChanged: (i) {
                        if (_programmatic) return;
                        setState(() => _hour12 = i + 1);
                        _emit();
                      },
                    ),
                    const SizedBox(height: 4),
                    _CompactArrowButton(
                      key: const Key('time_hour_down_btn'),
                      icon: Icons.keyboard_arrow_down_rounded,
                      tooltip: 'Decrease hour',
                      onPressed: () => _stepHour(-1),
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  ':',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: ColorTokens.darkNavy,
                  ),
                ),
              ),
              // Minute column (Up arrow -> Wheel -> Down arrow)
              Expanded(
                child: Column(
                  children: [
                    _CompactArrowButton(
                      key: const Key('time_min_up_btn'),
                      icon: Icons.keyboard_arrow_up_rounded,
                      tooltip: 'Increase minute',
                      onPressed: () => _stepMinute(1),
                    ),
                    const SizedBox(height: 4),
                    _WheelBox(
                      key: ValueKey('min_wheel_${_fiveMinStep ? 5 : 1}'),
                      wheelKey: const Key('time_min_wheel'),
                      controller: _minCtrl,
                      itemCount: mValues.length,
                      labelBuilder: (i) => mValues[i].toString().padLeft(2, '0'),
                      selectedIndex:
                          mValues.indexOf(_minute).clamp(0, mValues.length - 1),
                      onChanged: (i) {
                        if (_programmatic) return;
                        setState(() => _minute = mValues[i]);
                        _emit();
                      },
                    ),
                    const SizedBox(height: 4),
                    _CompactArrowButton(
                      key: const Key('time_min_down_btn'),
                      icon: Icons.keyboard_arrow_down_rounded,
                      tooltip: 'Decrease minute',
                      onPressed: () => _stepMinute(-1),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // Prominent AM / PM toggle pill
              SizedBox(
                width: 68,
                child: Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        key: const Key('time_am_btn'),
                        onPressed: () => _toggleAmPm(false),
                        style: ElevatedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          elevation: 0,
                          backgroundColor: !_isPm
                              ? ColorTokens.primaryBlue
                              : const Color(0xFFF1F5F9),
                          foregroundColor: !_isPm
                              ? Colors.white
                              : ColorTokens.darkNavy,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: !_isPm
                                  ? ColorTokens.primaryBlue
                                  : ColorTokens.border,
                            ),
                          ),
                        ),
                        child: const Text(
                          'AM',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        key: const Key('time_pm_btn'),
                        onPressed: () => _toggleAmPm(true),
                        style: ElevatedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          elevation: 0,
                          backgroundColor: _isPm
                              ? const Color(0xFF4F46E5)
                              : const Color(0xFFF1F5F9),
                          foregroundColor: _isPm
                              ? Colors.white
                              : ColorTokens.darkNavy,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: _isPm
                                  ? const Color(0xFF4F46E5)
                                  : ColorTokens.border,
                            ),
                          ),
                        ),
                        child: const Text(
                          'PM',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            key: const Key('time_wheel_summary'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Text(
              summary,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: Color(0xFF1E3A8A),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens [SimpleAmPmTimeWheel] inside a clean modal bottom sheet and returns
/// the selected 24-hour `'HH:mm'` string when confirmed.
Future<String?> showSimpleAmPmTimeWheelSheet(
  BuildContext context, {
  String initialHhmm = '09:00',
}) {
  String pending = MedicationReminder.normalizeHhmm(initialHhmm) ?? '09:00';
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetCtx) => StatefulBuilder(
      builder: (context, setSheetState) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: ColorTokens.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SimpleAmPmTimeWheel(
                timeHhmm: pending,
                onChanged: (next) => setSheetState(() => pending = next),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(sheetCtx),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        key: const Key('time_wheel_confirm_btn'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: ColorTokens.primaryBlue,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => Navigator.pop(sheetCtx, pending),
                        child: const Text(
                          'Set Time',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 4) Clear 3-pill selector for Food Timing (`Empty stomach`, `Before food`, `After food`).
class SimpleFoodTimingPills extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  final String keyPrefix;

  static const List<({String label, String stored, IconData icon})> options = [
    (
      label: 'Empty stomach',
      stored: 'Empty stomach',
      icon: Icons.water_drop_outlined,
    ),
    (
      label: 'Before food',
      stored: 'Before food',
      icon: Icons.no_meals_outlined,
    ),
    (
      label: 'After food',
      stored: 'After food',
      icon: Icons.restaurant_rounded,
    ),
  ];

  const SimpleFoodTimingPills({
    super.key,
    required this.value,
    required this.onChanged,
    this.keyPrefix = 'food_timing_pill_',
  });

  @override
  Widget build(BuildContext context) {
    final normalized = value.trim().toLowerCase();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Food Timing',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: ColorTokens.darkNavy,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < options.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: _FoodPill(
                  key: Key('$keyPrefix${options[i].stored}'),
                  label: options[i].label,
                  icon: options[i].icon,
                  selected: normalized == options[i].stored.toLowerCase(),
                  onTap: () => onChanged(options[i].stored),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _FoodPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _FoodPill({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? ColorTokens.careGreen : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? ColorTokens.careGreen : ColorTokens.border,
              width: selected ? 1.6 : 1.0,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? Colors.white : ColorTokens.textSecondary,
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: selected ? Colors.white : ColorTokens.darkNavy,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepperArrowButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onPressed;

  const _StepperArrowButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 48,
      height: 48,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: enabled ? const Color(0xFFEAF4FF) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: enabled ? onPressed : null,
            child: Center(
              child: Icon(
                icon,
                size: 28,
                color: enabled ? ColorTokens.primaryBlue : const Color(0xFF94A3B8),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactArrowButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const _CompactArrowButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      width: double.infinity,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: const Color(0xFFEAF4FF),
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onPressed,
            child: Center(
              child: Icon(icon, size: 28, color: ColorTokens.primaryBlue),
            ),
          ),
        ),
      ),
    );
  }
}

class _WheelBox extends StatelessWidget {
  final Key wheelKey;
  final FixedExtentScrollController controller;
  final int itemCount;
  final String Function(int index) labelBuilder;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  const _WheelBox({
    super.key,
    required this.wheelKey,
    required this.controller,
    required this.itemCount,
    required this.labelBuilder,
    required this.selectedIndex,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 90,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: ColorTokens.primaryBlue.withValues(alpha: 0.35),
              ),
            ),
          ),
          ListWheelScrollView.useDelegate(
            key: wheelKey,
            controller: controller,
            itemExtent: 34,
            diameterRatio: 1.35,
            perspective: 0.004,
            physics: const FixedExtentScrollPhysics(),
            onSelectedItemChanged: onChanged,
            childDelegate: ListWheelChildBuilderDelegate(
              childCount: itemCount,
              builder: (_, idx) {
                final isSelected = idx == selectedIndex;
                return Center(
                  child: Text(
                    labelBuilder(idx),
                    style: TextStyle(
                      fontSize: isSelected ? 22 : 15,
                      fontWeight: isSelected ? FontWeight.w900 : FontWeight.w600,
                      color: isSelected
                          ? ColorTokens.primaryBlue
                          : ColorTokens.textSecondary,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
