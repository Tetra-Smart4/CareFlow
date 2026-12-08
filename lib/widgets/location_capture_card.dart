import 'package:flutter/material.dart';
import '../core/theme/color_tokens.dart';

class LocationCaptureCard extends StatelessWidget {
  final Key? buttonKey;
  final bool isCapturing;
  final String? capturedSummary;
  final String? errorText;
  final Color accentColor;
  final VoidCallback onUseCurrentLocation;
  final VoidCallback? onClear;
  final String helperText;

  const LocationCaptureCard({
    super.key,
    this.buttonKey,
    required this.isCapturing,
    this.capturedSummary,
    this.errorText,
    this.accentColor = ColorTokens.primaryBlue,
    required this.onUseCurrentLocation,
    this.onClear,
    this.helperText = 'Automatically attach your current coordinates without typing full address lines.',
  });

  @override
  Widget build(BuildContext context) {
    final hasLocation =
        capturedSummary != null && capturedSummary!.trim().isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ColorTokens.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: hasLocation
              ? accentColor.withValues(alpha: 0.45)
              : ColorTokens.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    hasLocation
                        ? Icons.my_location_rounded
                        : Icons.location_searching_rounded,
                    size: 18,
                    color: accentColor,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    hasLocation ? 'Location Captured' : 'Current Location',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: ColorTokens.darkNavy,
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                key: buttonKey,
                onPressed: isCapturing ? null : onUseCurrentLocation,
                style: OutlinedButton.styleFrom(
                  foregroundColor: accentColor,
                  side: BorderSide(color: accentColor.withValues(alpha: 0.5)),
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: isCapturing
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(accentColor),
                        ),
                      )
                    : const Icon(Icons.my_location_rounded, size: 17),
                label: Text(
                  isCapturing ? 'Detecting...' : 'Use Current Location',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (hasLocation)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(Icons.check_circle_outline, size: 16, color: accentColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      capturedSummary!,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: accentColor,
                      ),
                    ),
                  ),
                  if (onClear != null)
                    InkWell(
                      onTap: onClear,
                      child: const Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: ColorTokens.textMuted,
                      ),
                    ),
                ],
              ),
            )
          else
            Text(
              helperText,
              style: const TextStyle(
                fontSize: 12,
                color: ColorTokens.textSecondary,
              ),
            ),
          if (errorText != null && errorText!.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              errorText!,
              style: const TextStyle(
                fontSize: 12,
                color: ColorTokens.error,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
