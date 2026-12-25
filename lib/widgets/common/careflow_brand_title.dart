import 'package:flutter/material.dart';
import '../../core/theme/color_tokens.dart';

/// CareFlow brand logo icon matching the splash screen design.
///
/// Uses the signature CareFlow gradient (royal blue to emerald green),
/// soft elevation shadow, and rounded corner styling.
class CareFlowLogoIcon extends StatelessWidget {
  final double size;
  final double borderRadius;
  final double iconSize;
  final bool hasShadow;
  final bool useAssetImage;

  const CareFlowLogoIcon({
    super.key,
    this.size = 30.0,
    this.borderRadius = 9.0,
    this.iconSize = 17.0,
    this.hasShadow = true,
    this.useAssetImage = false,
  });

  Widget _buildSplashGradientIcon() {
    const Color primaryBlue = Color(0xFF1976D2);
    const Color primaryGreen = Color(0xFF26A69A);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [primaryBlue, primaryGreen],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: hasShadow
            ? [
                BoxShadow(
                  color: primaryBlue.withValues(alpha: 0.22),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.favorite_rounded,
        color: Colors.white,
        size: iconSize,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (useAssetImage) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Image.asset(
          'assets/images/careflow_logo.png',
          width: size,
          height: size,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => _buildSplashGradientIcon(),
        ),
      );
    }

    return _buildSplashGradientIcon();
  }
}

/// Crisp vector CareFlow AI logo pairing CareFlow's blue-to-emerald heart +
/// medical cross with a luminous violet/indigo 4-point AI sparkle star.
/// Renders cleanly offline on Android, Web, and tests at any size.
class CareFlowAiLogo extends StatelessWidget {
  final double size;
  final bool showContainer;

  const CareFlowAiLogo({
    super.key,
    this.size = 32.0,
    this.showContainer = true,
  });

  @override
  Widget build(BuildContext context) {
    final mark = CustomPaint(
      size: Size.square(showContainer ? size * 0.72 : size),
      painter: _CareFlowAiMarkPainter(),
    );

    if (!showContainer) {
      return SizedBox.square(
        key: const Key('careflow_ai_logo'),
        dimension: size,
        child: mark,
      );
    }

    return Container(
      key: const Key('careflow_ai_logo'),
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(
          color: const Color(0xFFC7D2FE),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4F46E5).withValues(alpha: 0.14),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: mark,
    );
  }
}

class _CareFlowAiMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Heart silhouette (left blue half, right emerald half matching CareFlow logo)
    final heart = Path()
      ..moveTo(w * 0.48, h * 0.88)
      ..cubicTo(w * 0.14, h * 0.64, w * 0.04, h * 0.36, w * 0.22, h * 0.21)
      ..cubicTo(w * 0.34, h * 0.12, w * 0.44, h * 0.20, w * 0.48, h * 0.30)
      ..cubicTo(w * 0.52, h * 0.20, w * 0.62, h * 0.12, w * 0.74, h * 0.21)
      ..cubicTo(w * 0.92, h * 0.36, w * 0.82, h * 0.64, w * 0.48, h * 0.88)
      ..close();

    canvas.save();
    canvas.clipPath(heart);
    final leftPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF0B5FE5), Color(0xFF1976D2)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, w * 0.48, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.48, h), leftPaint);

    final rightPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF22C55E), Color(0xFF0D9488)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(w * 0.48, 0, w * 0.52, h));
    canvas.drawRect(Rect.fromLTWH(w * 0.48, 0, w * 0.52, h), rightPaint);
    canvas.restore();

    // 2. Centered crisp white rounded medical cross
    final crossPaint = Paint()..color = Colors.white;
    final barThick = w * 0.14;
    final barLen = w * 0.36;
    final cx = w * 0.48;
    final cy = h * 0.48;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx, cy), width: barThick, height: barLen),
        Radius.circular(barThick * 0.35),
      ),
      crossPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx, cy), width: barLen, height: barThick),
        Radius.circular(barThick * 0.35),
      ),
      crossPaint,
    );

    // 3. Luminous violet/indigo 4-point AI sparkle star at top-right shoulder
    final sx = w * 0.80;
    final sy = h * 0.22;
    final sr = w * 0.20;
    final inner = sr * 0.30;
    final sparkle = Path()
      ..moveTo(sx, sy - sr)
      ..quadraticBezierTo(sx + inner * 0.5, sy - inner * 0.5, sx + sr, sy)
      ..quadraticBezierTo(sx + inner * 0.5, sy + inner * 0.5, sx, sy + sr)
      ..quadraticBezierTo(sx - inner * 0.5, sy + inner * 0.5, sx - sr, sy)
      ..quadraticBezierTo(sx - inner * 0.5, sy - inner * 0.5, sx, sy - sr)
      ..close();

    canvas.drawPath(
      sparkle,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.055,
    );
    canvas.drawPath(
      sparkle,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF6366F1), Color(0xFF9333EA)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(Rect.fromCircle(center: Offset(sx, sy), radius: sr)),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Full horizontal CareFlow logo wrapping `assets/images/careflow_logo.png`
/// with a graceful vector fallback.
class CareFlowLogo extends StatelessWidget {
  final double height;

  const CareFlowLogo({
    super.key,
    this.height = 32,
  });

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/images/careflow_logo.png',
      height: height,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) => CareFlowBrandTitle(
        iconSize: height * 0.9,
        fontSize: height * 0.54,
      ),
    );
  }
}

/// Navigation bar / header brand component.
///
/// Renders a clean, well-aligned CareFlow logo icon right next to the "CareFlow" brand name,
/// matching the color scheme, typography, and layout of the application headers.
class CareFlowBrandTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  final double iconSize;
  final double fontSize;
  final Color? textColor;
  final VoidCallback? onTap;
  final bool useAssetImage;

  const CareFlowBrandTitle({
    super.key,
    this.title = 'CareFlow',
    this.subtitle,
    this.iconSize = 30.0,
    this.fontSize = 20.0,
    this.textColor,
    this.onTap,
    this.useAssetImage = false,
  });

  @override
  Widget build(BuildContext context) {
    final titleContent = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        CareFlowLogoIcon(
          size: iconSize,
          borderRadius: iconSize * 0.30,
          iconSize: iconSize * 0.58,
          useAssetImage: useAssetImage,
        ),
        const SizedBox(width: 10),
        if (subtitle == null || subtitle!.isEmpty)
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w800,
                color: textColor ?? ColorTokens.darkNavy,
                letterSpacing: -0.4,
              ),
            ),
          )
        else
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w800,
                    color: textColor ?? ColorTokens.darkNavy,
                    letterSpacing: -0.4,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: ColorTokens.textSecondary,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
      ],
    );

    if (onTap != null) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: titleContent,
        ),
      );
    }

    return titleContent;
  }
}
