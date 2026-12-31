import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/shadow_theme.dart';
import 'micro_interactions.dart';

/// Full-screen interactive swipe-right-to-go-back transition inspired by modern
/// non-edge-restricted mobile navigation. Respects `PopScope` and yields
/// naturally to inner horizontal drags (e.g. `PageView`, sliders, maps).
class SwipeBackPageTransitionsBuilder extends PageTransitionsBuilder {
  const SwipeBackPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final secondaryCurved = CurvedAnimation(
      parent: secondaryAnimation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    return SlideTransition(
      position: Tween<Offset>(
        begin: Offset.zero,
        end: const Offset(-0.22, 0),
      ).animate(secondaryCurved),
      child: _SwipeBackGestureSurface(
        route: route,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1.0, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      ),
    );
  }
}

class _SwipeBackGestureSurface<T> extends StatefulWidget {
  final PageRoute<T> route;
  final Widget child;

  const _SwipeBackGestureSurface({
    required this.route,
    required this.child,
  });

  @override
  State<_SwipeBackGestureSurface<T>> createState() =>
      _SwipeBackGestureSurfaceState<T>();
}

class _SwipeBackGestureSurfaceState<T> extends State<_SwipeBackGestureSurface<T>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _snapCtrl;
  double _dragOffset = 0;
  double _snapFrom = 0;
  double _snapTo = 0;
  bool _poppingOnFinish = false;

  @override
  void initState() {
    super.initState();
    _snapCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )
      ..addListener(() {
        final t = Curves.easeOutCubic.transform(_snapCtrl.value);
        setState(() => _dragOffset = _snapFrom + (_snapTo - _snapFrom) * t);
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && _poppingOnFinish) {
          _poppingOnFinish = false;
          if (mounted && widget.route.isCurrent) {
            widget.route.navigator?.pop();
          }
        }
      });
  }

  @override
  void dispose() {
    _snapCtrl.dispose();
    super.dispose();
  }

  bool get _canDrag =>
      !widget.route.isFirst &&
      widget.route.isCurrent &&
      widget.route.popDisposition == RoutePopDisposition.pop;

  void _onDragStart(DragStartDetails details) {
    if (!_canDrag) return;
    _snapCtrl.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_canDrag) return;
    final next = _dragOffset + details.delta.dx;
    if (next < 0) {
      if (_dragOffset != 0) setState(() => _dragOffset = 0);
      return;
    }
    setState(() => _dragOffset = next);
  }

  void _onDragEnd(DragEndDetails details) {
    if (_dragOffset <= 0) return;
    final width = MediaQuery.of(context).size.width;
    final velocity = details.primaryVelocity ?? 0;
    final shouldPop = _dragOffset > width * 0.30 || velocity > 680;
    _snapFrom = _dragOffset;
    _snapTo = shouldPop ? width : 0;
    _poppingOnFinish = shouldPop;
    if (shouldPop) {
      HapticFeedback.selectionClick();
    }
    _snapCtrl.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.route.isFirst) return widget.child;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      child: _dragOffset <= 0
          ? widget.child
          : DecoratedBox(
              decoration: BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.38),
                    blurRadius: 24,
                    offset: const Offset(-6, 0),
                  ),
                ],
              ),
              child: Transform.translate(
                offset: Offset(_dragOffset, 0),
                child: widget.child,
              ),
            ),
    );
  }
}

/// Action entry displayed inside the morphing quick-menu FAB or long-press
/// shortcut sheet.
class QuickNavAction {
  final IconData icon;
  final String label;
  final String? subtitle;
  final Color? accent;
  final VoidCallback onTap;

  const QuickNavAction({
    required this.icon,
    required this.label,
    this.subtitle,
    this.accent,
    required this.onTap,
  });
}

/// Compact glass quick-action button that morphs smoothly into a floating menu
/// right beside the bottom pill dock.
class MorphingQuickMenu extends StatelessWidget {
  final bool expanded;
  final bool compact;
  final List<QuickNavAction> actions;
  final VoidCallback onToggle;

  const MorphingQuickMenu({
    super.key,
    required this.expanded,
    required this.compact,
    required this.actions,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final size = compact ? 48.0 : 54.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          switchInCurve: Curves.easeOutBack,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              alignment: Alignment.bottomRight,
              scale: Tween<double>(begin: 0.78, end: 1.0).animate(anim),
              child: child,
            ),
          ),
          child: !expanded
              ? const SizedBox.shrink(key: ValueKey('menu_closed'))
              : Padding(
                  key: const ValueKey('menu_open'),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _buildMenuCard(),
                ),
        ),
        TactilePress(
          onTap: () {
            HapticFeedback.selectionClick();
            onToggle();
          },
          scaleDown: 0.90,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: expanded
                  ? ShadowTheme.surfaceElevated
                  : ShadowTheme.signalRed,
              shape: BoxShape.circle,
              border: Border.all(
                color: expanded
                    ? ShadowTheme.borderBright
                    : ShadowTheme.signalRed.withValues(alpha: 0.55),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: ShadowTheme.isLight ? 0.16 : 0.42,
                  ),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: AnimatedRotation(
              turns: expanded ? 0.125 : 0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              child: Icon(
                Icons.add_rounded,
                size: compact ? 24 : 26,
                color: expanded ? ShadowTheme.textPrimary : ShadowTheme.onAccent,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMenuCard() {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0)
            Divider(
              height: 1,
              color: ShadowTheme.border.withValues(alpha: 0.65),
            ),
          _QuickMenuRow(
            action: actions[i],
            onTap: () {
              onToggle();
              actions[i].onTap();
            },
          ),
        ],
      ],
    );

    return SizedBox(
      width: 224,
      child: ShadowTheme.isCrystalGlass
          ? GlassSurface(
              borderRadius: 22,
              padding: const EdgeInsets.symmetric(vertical: 6),
              blurSigma: 14,
              borderColor: ShadowTheme.borderBright,
              child: content,
            )
          : Container(
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: ShadowTheme.modalSurface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: ShadowTheme.borderBright),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: ShadowTheme.isLight ? 0.16 : 0.46,
                    ),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: content,
            ),
    );
  }
}

class _QuickMenuRow extends StatelessWidget {
  final QuickNavAction action;
  final VoidCallback onTap;

  const _QuickMenuRow({required this.action, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final accent = action.accent ?? ShadowTheme.signalRed;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(action.icon, size: 17, color: accent),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ShadowTheme.bodyFont(
                  size: 13.5,
                  weight: FontWeight.w700,
                  color: ShadowTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows a compact haptic shortcut sheet when holding down a dock tab.
Future<void> showDockShortcutsSheet(
  BuildContext context, {
  required String title,
  required List<QuickNavAction> actions,
}) {
  HapticFeedback.mediumImpact();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: ShadowTheme.modalSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: ShadowTheme.borderBright,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              title.toUpperCase(),
              style: ShadowTheme.badgeFont(
                size: 10.5,
                letterSpacing: 1.4,
                color: ShadowTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 10),
            for (final action in actions)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: ShadowTheme.surfaceElevated.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      action.onTap();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: (action.accent ?? ShadowTheme.signalRed)
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(
                              action.icon,
                              size: 19,
                              color: action.accent ?? ShadowTheme.signalRed,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  action.label,
                                  style: ShadowTheme.bodyFont(
                                    size: 14,
                                    weight: FontWeight.w700,
                                    color: ShadowTheme.textPrimary,
                                  ),
                                ),
                                if (action.subtitle != null)
                                  Text(
                                    action.subtitle!,
                                    style: ShadowTheme.bodyFont(
                                      size: 11.5,
                                      color: ShadowTheme.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: ShadowTheme.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
