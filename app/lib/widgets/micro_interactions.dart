import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/shadow_theme.dart';

/// Tactile press-down spring scale (0%-blur, GPU-light).
class TactilePress extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double scaleDown;

  const TactilePress({
    super.key,
    required this.child,
    this.onTap,
    this.scaleDown = 0.96,
  });

  @override
  State<TactilePress> createState() => _TactilePressState();
}

class _TactilePressState extends State<TactilePress> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap != null ? (_) => setState(() => _pressed = true) : null,
      onTapUp: widget.onTap != null
          ? (_) {
              setState(() => _pressed = false);
              HapticFeedback.selectionClick();
              widget.onTap?.call();
            }
          : null,
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? widget.scaleDown : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// 0%-blur clear-glass capsule selector with a gliding pill indicator.
class GlidingSegmentedTabs extends StatelessWidget {
  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  const GlidingSegmentedTabs({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final count = labels.length.clamp(1, 8);
    final alignX = count == 1 ? 0.0 : -1.0 + (2.0 * selectedIndex / (count - 1));
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: ShadowTheme.glass,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: ShadowTheme.borderBright),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            alignment: Alignment(alignX, 0),
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutBack,
            child: FractionallySizedBox(
              widthFactor: 1 / count,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: ShadowTheme.signalRed,
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < labels.length; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (i != selectedIndex) {
                        HapticFeedback.selectionClick();
                        onChanged(i);
                      }
                    },
                    child: Center(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 180),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: i == selectedIndex
                              ? FontWeight.w800
                              : FontWeight.w600,
                          color: i == selectedIndex
                              ? ShadowTheme.onAccent
                              : ShadowTheme.textSecondary,
                        ),
                        child: Text(
                          labels[i],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Pill button that fills smoothly left-to-right while held before firing.
class HoldToConfirmButton extends StatefulWidget {
  final String label;
  final String holdingLabel;
  final IconData icon;
  final Color? color;
  final Duration duration;
  final VoidCallback? onConfirmed;

  const HoldToConfirmButton({
    super.key,
    required this.label,
    this.holdingLabel = 'Keep holding…',
    this.icon = Icons.delete_outline_rounded,
    this.color,
    this.duration = const Duration(milliseconds: 1100),
    required this.onConfirmed,
  });

  @override
  State<HoldToConfirmButton> createState() => _HoldToConfirmButtonState();
}

class _HoldToConfirmButtonState extends State<HoldToConfirmButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && !_completed) {
          _completed = true;
          HapticFeedback.heavyImpact();
          widget.onConfirmed?.call();
          Future.delayed(const Duration(milliseconds: 400), () {
            if (mounted) {
              _completed = false;
              _ctrl.reset();
            }
          });
        }
      });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: widget.onConfirmed != null
          ? (_) {
              _completed = false;
              HapticFeedback.selectionClick();
              _ctrl.forward(from: 0);
            }
          : null,
      onTapUp: (_) {
        if (!_completed) _ctrl.reverse();
      },
      onTapCancel: () {
        if (!_completed) _ctrl.reverse();
      },
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final p = _ctrl.value;
          final c = widget.color ?? ShadowTheme.hunterAccent;
          return ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              height: 46,
              decoration: BoxDecoration(
                color: c.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: c.withValues(alpha: 0.45)),
              ),
              child: Stack(
                children: [
                  FractionallySizedBox(
                    widthFactor: p,
                    heightFactor: 1,
                    child: Container(color: c.withValues(alpha: 0.85)),
                  ),
                  Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _completed ? Icons.check_rounded : widget.icon,
                          size: 17,
                          color: p > 0.45 ? Colors.white : c,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _completed
                              ? 'Confirmed'
                              : (p > 0.04 ? widget.holdingLabel : widget.label),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: p > 0.45 ? Colors.white : c,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Horizontal Error Shake animation driven by incrementing [shakeTrigger].
class ShakeWidget extends StatefulWidget {
  final int shakeTrigger;
  final Widget child;

  const ShakeWidget({
    super.key,
    required this.shakeTrigger,
    required this.child,
  });

  @override
  State<ShakeWidget> createState() => _ShakeWidgetState();
}

class _ShakeWidgetState extends State<ShakeWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
  }

  @override
  void didUpdateWidget(covariant ShakeWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.shakeTrigger != oldWidget.shakeTrigger && widget.shakeTrigger > 0) {
      HapticFeedback.heavyImpact();
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        final t = _ctrl.value;
        final dx = t == 0
            ? 0.0
            : (1.0 - t) * 10.0 * ((t * 6.0).floor().isEven ? 1.0 : -1.0);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: widget.child,
    );
  }
}

/// Download / action button whose interior fills left-to-right with progress.
class LiquidFillProgressButton extends StatelessWidget {
  final bool active;
  final double progress;
  final String idleLabel;
  final String activeLabel;
  final IconData icon;
  final VoidCallback? onPressed;

  const LiquidFillProgressButton({
    super.key,
    required this.active,
    required this.progress,
    required this.idleLabel,
    required this.activeLabel,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final pct = (progress.clamp(0.0, 1.0) * 100).round();
    return TactilePress(
      onTap: active ? null : onPressed,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          height: 50,
          decoration: BoxDecoration(
            color: active
                ? ShadowTheme.signalRed.withValues(alpha: 0.20)
                : ShadowTheme.signalRed,
            borderRadius: BorderRadius.circular(16),
            border: active
                ? Border.all(color: ShadowTheme.signalRed.withValues(alpha: 0.6))
                : null,
          ),
          child: Stack(
            children: [
              if (active)
                AnimatedFractionallySizedBox(
                  duration: const Duration(milliseconds: 180),
                  widthFactor: progress.clamp(0.04, 1.0),
                  heightFactor: 1,
                  child: Container(color: ShadowTheme.signalRed),
                ),
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 18, color: ShadowTheme.onAccent),
                    const SizedBox(width: 8),
                    Text(
                      active ? '$activeLabel $pct%' : idleLabel,
                      style: ShadowTheme.buttonFont(
                        size: 15,
                        color: ShadowTheme.onAccent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
