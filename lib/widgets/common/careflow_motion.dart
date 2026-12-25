import 'package:flutter/material.dart';

/// Lightweight tap-scale feedback wrapper tuned for smooth 60fps performance
/// on budget Android phones and Flutter Web.
class CareFlowTapScale extends StatefulWidget {
  const CareFlowTapScale({
    super.key,
    required this.child,
    this.onTap,
    this.scaleDown = 0.96,
    this.duration = const Duration(milliseconds: 110),
  });

  final Widget child;
  final VoidCallback? onTap;
  final double scaleDown;
  final Duration duration;

  @override
  State<CareFlowTapScale> createState() => _CareFlowTapScaleState();
}

class _CareFlowTapScaleState extends State<CareFlowTapScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value && mounted) {
      setState(() => _pressed = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final child = AnimatedScale(
      scale: _pressed ? widget.scaleDown : 1.0,
      duration: widget.duration,
      curve: Curves.easeOutCubic,
      child: widget.child,
    );

    if (widget.onTap == null) {
      return Listener(
        onPointerDown: (_) => _setPressed(true),
        onPointerUp: (_) => _setPressed(false),
        onPointerCancel: (_) => _setPressed(false),
        child: child,
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      onTap: widget.onTap,
      child: child,
    );
  }
}

/// Smooth soft-pulsing 3-dot indicator used for CareFlow AI thinking states.
class CareFlowThinkingDots extends StatefulWidget {
  const CareFlowThinkingDots({
    super.key,
    this.color = const Color(0xFF4F46E5),
    this.dotSize = 6.0,
  });

  final Color color;
  final double dotSize;

  @override
  State<CareFlowThinkingDots> createState() => _CareFlowThinkingDotsState();
}

class _CareFlowThinkingDotsState extends State<CareFlowThinkingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final phase = (_controller.value * 3.0 - i) % 3.0;
            final active = phase >= 0 && phase < 1.15;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: widget.dotSize,
                height: widget.dotSize,
                decoration: BoxDecoration(
                  color: widget.color.withValues(alpha: active ? 1.0 : 0.28),
                  shape: BoxShape.circle,
                ),
              ),
            );
          }),
        );
      },
    );
  }
}

/// Soft fade/scale swap helper for icons, counters, and status pills.
class CareFlowAnimatedSwap extends StatelessWidget {
  const CareFlowAnimatedSwap({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 200),
  });

  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (c, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(anim),
          child: c,
        ),
      ),
      child: child,
    );
  }
}
