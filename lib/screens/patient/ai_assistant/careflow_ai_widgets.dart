import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/theme/app_colors.dart';

/// Common OTC medicine keywords promoted automatically into clickable medicine
/// chips if not already explicitly wrapped as `[Med](medicine:Med)`.
final RegExp _autoOtcMedicineRegex = RegExp(
  r'\b(Dolo\s*650|Paracetamol(?:\s*\d+\s*mg)?|Cetirizine(?:\s*\d+\s*mg)?|Ibuprofen(?:\s*\d+\s*mg)?|Pantoprazole(?:\s*\d+\s*mg)?|Azithromycin(?:\s*\d+\s*mg)?|Metformin(?:\s*\d+\s*mg)?|Levothyroxine(?:\s*\d+\s*mcg)?|Thyronorm|Digene|ORS)\b',
  caseSensitive: false,
);

final RegExp _inlineTokenRegex = RegExp(
  r'\[([^\]]+)\]\((medicine|clinic):([^)]+)\)|\*\*([^*]+)\*\*',
);

/// Promotes bare OTC medicine mentions inside a single text line to markdown
/// `[Medicine](medicine:Encoded)` syntax unless already inside `[...](...)`.
String enrichMedicineMarkdownLinks(String line) {
  if (line.contains('](medicine:')) {
    return line;
  }
  return line.replaceAllMapped(_autoOtcMedicineRegex, (m) {
    final med = m.group(0)!.trim();
    return '[$med](medicine:${Uri.encodeComponent(med)})';
  });
}

/// Renders CareFlow AI responses cleanly with numbered step badges, bold
/// section labels, comfortable line spacing, and interactive medicine/clinic links.
class CareFlowFormattedMessageBody extends StatelessWidget {
  const CareFlowFormattedMessageBody({
    super.key,
    required this.text,
    required this.onMedicineTap,
    required this.onClinicTap,
  });

  final String text;
  final void Function(String medicineName) onMedicineTap;
  final void Function(String clinicQuery) onClinicTap;

  @override
  Widget build(BuildContext context) {
    final rawLines = text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    if (rawLines.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (int i = 0; i < rawLines.length; i++) ...[
          _buildFormattedLine(context, rawLines[i]),
          if (i < rawLines.length - 1) const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildFormattedLine(BuildContext context, String line) {
    final numMatch = RegExp(r'^(\d+)\.\s+(.*)$').firstMatch(line);
    if (numMatch != null) {
      final stepNum = numMatch.group(1)!;
      final rest = numMatch.group(2)!;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            margin: const EdgeInsets.only(top: 1, right: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2FF),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: const Color(0xFFC7D2FE)),
            ),
            alignment: Alignment.center,
            child: Text(
              stepNum,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF4F46E5),
              ),
            ),
          ),
          Expanded(child: _buildRichTextLine(rest)),
        ],
      );
    }

    final bulletMatch = RegExp(r'^[•\-*]\s+(.*)$').firstMatch(line);
    if (bulletMatch != null) {
      final rest = bulletMatch.group(1)!;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 6, right: 8, left: 4),
            child: CircleAvatar(
              radius: 3,
              backgroundColor: Color(0xFF4F46E5),
            ),
          ),
          Expanded(child: _buildRichTextLine(rest)),
        ],
      );
    }

    return _buildRichTextLine(line);
  }

  Widget _buildRichTextLine(String line) {
    final enriched = enrichMedicineMarkdownLinks(line);
    final spans = <InlineSpan>[];
    var cursor = 0;

    for (final match in _inlineTokenRegex.allMatches(enriched)) {
      if (match.start > cursor) {
        spans.add(
          TextSpan(
            text: enriched.substring(cursor, match.start),
          ),
        );
      }

      if (match.group(4) != null) {
        spans.add(
          TextSpan(
            text: match.group(4),
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
        );
      } else {
        final label = match.group(1) ?? '';
        final scheme = match.group(2) ?? '';
        final encodedTarget = match.group(3) ?? label;
        final decodedTarget = Uri.decodeComponent(encodedTarget);

        final isMedicine = scheme == 'medicine';
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
              child: InkWell(
                key: Key(
                  isMedicine
                      ? 'med_link_$decodedTarget'
                      : 'clinic_link_$decodedTarget',
                ),
                borderRadius: BorderRadius.circular(8),
                onTap: () => isMedicine
                    ? onMedicineTap(decodedTarget)
                    : onClinicTap(decodedTarget),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: isMedicine
                        ? const Color(0xFFECFDF5)
                        : const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isMedicine
                          ? const Color(0xFF6EE7B7)
                          : const Color(0xFF93C5FD),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isMedicine
                            ? Icons.medication_rounded
                            : Icons.local_hospital_rounded,
                        size: 13,
                        color: isMedicine
                            ? const Color(0xFF047857)
                            : AppColors.primaryBlue,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: isMedicine
                                ? const Color(0xFF065F46)
                                : const Color(0xFF1D4ED8),
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                      const SizedBox(width: 3),
                      Icon(
                        Icons.arrow_outward_rounded,
                        size: 11,
                        color: isMedicine
                            ? const Color(0xFF047857)
                            : const Color(0xFF1D4ED8),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }
      cursor = match.end;
    }

    if (cursor < enriched.length) {
      spans.add(TextSpan(text: enriched.substring(cursor)));
    }

    return Text.rich(
      TextSpan(
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 14,
          height: 1.5,
        ),
        children: spans,
      ),
    );
  }
}

/// Visual educational care diagram rendered inside CareFlow AI chat bubbles.
class CareFlowVisualDiagramCard extends StatelessWidget {
  const CareFlowVisualDiagramCard({
    super.key,
    required this.diagram,
    this.imageUrl,
  });

  final Map<String, dynamic> diagram;
  final String? imageUrl;

  IconData _iconFor(String raw) {
    switch (raw.toLowerCase()) {
      case 'water':
        return Icons.water_drop_rounded;
      case 'thermometer':
        return Icons.thermostat_rounded;
      case 'steam':
        return Icons.air_rounded;
      case 'medicine':
        return Icons.medication_rounded;
      case 'plate':
      case 'food':
        return Icons.restaurant_rounded;
      case 'activity':
        return Icons.directions_walk_rounded;
      case 'clock':
        return Icons.access_time_filled_rounded;
      case 'clinic':
        return Icons.local_hospital_rounded;
      case 'chart':
        return Icons.show_chart_rounded;
      default:
        return Icons.favorite_rounded;
    }
  }

  Color _colorForIndex(int i) {
    const palette = [
      Color(0xFF0284C7),
      Color(0xFF0D9488),
      Color(0xFF7C3AED),
      Color(0xFF15803D),
      Color(0xFFD97706),
      Color(0xFF2563EB),
    ];
    return palette[i % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final title = (diagram['title'] ?? 'CareFlow Visual Care Guide').toString();
    final subtitle = (diagram['subtitle'] ?? '').toString().trim();
    final tip = (diagram['tip'] ?? '').toString().trim();
    final rawSteps = diagram['steps'] is List
        ? (diagram['steps'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : <Map<String, dynamic>>[];

    return Container(
      key: const Key('care_diagram_card'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFF0F9FF), Color(0xFFF5F3FF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFBAE6FD), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFF0284C7),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.schema_rounded,
                  size: 16,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (imageUrl != null && imageUrl!.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.network(
                imageUrl!,
                height: 170,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ],
          if (rawSteps.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (int idx = 0; idx < rawSteps.length; idx++) ...[
              _buildStepNode(
                idx: idx,
                step: rawSteps[idx],
                accent: _colorForIndex(idx),
              ),
              if (idx < rawSteps.length - 1)
                Padding(
                  padding: const EdgeInsets.only(left: 19),
                  child: Container(
                    width: 2,
                    height: 14,
                    color: _colorForIndex(idx).withValues(alpha: 0.45),
                  ),
                ),
            ],
          ],
          if (tip.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFBAE6FD)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.lightbulb_outline_rounded,
                    size: 15,
                    color: Color(0xFF0284C7),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      tip,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF0369A1),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStepNode({
    required int idx,
    required Map<String, dynamic> step,
    required Color accent,
  }) {
    final stepTitle = (step['title'] ?? 'Step ${idx + 1}').toString();
    final caption = (step['caption'] ?? '').toString();
    final icon = _iconFor((step['icon_name'] ?? 'wellness').toString());
    final stepNo = step['step']?.toString() ?? '${idx + 1}';

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$stepNo. $stepTitle',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                if (caption.isNotEmpty)
                  Text(
                    caption,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textPrimary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Interactive Nearest Clinics & Hospitals bottom sheet triggered from clickable
/// medicine links or clinic links inside CareFlow AI messages.
class CareFlowNearestClinicsSheet extends StatelessWidget {
  const CareFlowNearestClinicsSheet({
    super.key,
    required this.title,
    required this.subtitle,
    required this.searchQuery,
    required this.clinics,
    required this.loading,
    this.launchUrlCallback,
    this.onBookClinicTap,
  });

  final String title;
  final String subtitle;
  final String searchQuery;
  final List<Map<String, dynamic>> clinics;
  final bool loading;
  final Future<bool> Function(Uri uri)? launchUrlCallback;
  final VoidCallback? onBookClinicTap;

  Future<void> _openInMapsOrChrome(BuildContext context, String query) async {
    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(query)}',
    );
    final ok = launchUrlCallback != null
        ? await launchUrlCallback!(uri)
        : await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open Google Maps / Chrome on this device.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      key: const Key('nearest_clinics_sheet'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.local_hospital_rounded,
                    color: Color(0xFF047857),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              key: const Key('open_all_chrome_maps_btn'),
              onPressed: () => _openInMapsOrChrome(context, searchQuery),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              icon: const Icon(Icons.open_in_browser_rounded, size: 18),
              label: const Text(
                'Open Nearby Clinics & Pharmacies in Chrome',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 12),
            if (loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (clinics.isEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Text(
                  'No local approved clinics matched in CareFlow yet. Use the button above to search nearby hospitals and pharmacies in Google Chrome / Maps.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: clinics.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final c = clinics[idx];
                    final name = (c['name'] ?? 'Approved Clinic').toString();
                    final type = (c['clinic_type'] ?? 'Clinic').toString();
                    final addressParts = [
                      c['address']?.toString().trim() ?? '',
                      c['city']?.toString().trim() ?? '',
                      c['state']?.toString().trim() ?? '',
                    ].where((s) => s.isNotEmpty).join(', ');
                    final phone = (c['phone'] ?? '').toString().trim();

                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  type,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primaryBlue,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (addressParts.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              addressParts,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                          if (phone.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Phone: $phone',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OutlinedButton.icon(
                                key: Key('open_chrome_maps_btn_$idx'),
                                onPressed: () => _openInMapsOrChrome(
                                  context,
                                  '$name $addressParts',
                                ),
                                icon: const Icon(Icons.map_outlined, size: 15),
                                label: const Text(
                                  'Open in Maps',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                              if (onBookClinicTap != null)
                                FilledButton(
                                  onPressed: onBookClinicTap,
                                  child: const Text(
                                    'Book Visit',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
