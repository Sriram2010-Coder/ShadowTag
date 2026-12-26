import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config.dart';
import '../services/update_service.dart';
import '../theme/shadow_theme.dart';

Future<void> showUpdateNotificationSheet(
  BuildContext context,
  AppReleaseInfo release,
) async {
  UpdateService.setSheetVisible(true);
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => _UpdateNotificationSheet(release: release),
    );
  } finally {
    UpdateService.setSheetVisible(false);
  }
}

class _UpdateNotificationSheet extends StatefulWidget {
  final AppReleaseInfo release;

  const _UpdateNotificationSheet({required this.release});

  @override
  State<_UpdateNotificationSheet> createState() =>
      _UpdateNotificationSheetState();
}

class _UpdateNotificationSheetState extends State<_UpdateNotificationSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _startUpdate() async {
    if (UpdateService.downloadState.value.readyToRestart) {
      await UpdateService.completePlayUpdate();
      return;
    }
    final ok = await UpdateService.startBackgroundDownload(widget.release);
    if (!mounted) return;
    if (ok && !widget.release.isPlayStoreUpdate) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final sizeMb = widget.release.apkSizeBytes != null
        ? ' · ${(widget.release.apkSizeBytes! / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '';

    return ValueListenableBuilder<UpdateDownloadState>(
      valueListenable: UpdateService.downloadState,
      builder: (_, dlState, __) {
        final downloading = dlState.isDownloading;
        final readyToRestart = dlState.readyToRestart;
        final progress = dlState.progress;
        final error = downloading ? null : dlState.error;

        return PopScope(
          canPop: !downloading,
          child: Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      decoration: BoxDecoration(
        color: ShadowTheme.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: ShadowTheme.signalRed.withValues(alpha: 0.45),
          width: 1.4,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Signal Red hero header matching ShadowTag brand cards
            Container(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
              decoration: BoxDecoration(
                color: ShadowTheme.signalRed,
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: RadarRingPainter(
                        color: Colors.white.withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.25),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                RepaintBoundary(
                                  child: AnimatedBuilder(
                                    animation: _pulseCtrl,
                                    builder: (_, __) {
                                      final bob = math.sin(
                                              _pulseCtrl.value * 2 * math.pi) *
                                          2.2;
                                      return Transform.translate(
                                        offset: Offset(0, bob),
                                        child: const Icon(
                                          Icons.arrow_downward_rounded,
                                          size: 12,
                                          color: ShadowTheme.fitnessLime,
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'NEW DROP · $appVersionLabel → ${widget.release.versionTag}$sizeMb',
                                  style: ShadowTheme.badgeFont(
                                    size: 10.5,
                                    letterSpacing: 1.1,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          RepaintBoundary(
                            child: AnimatedBuilder(
                              animation: _pulseCtrl,
                              builder: (_, __) {
                                final t = _pulseCtrl.value;
                                return SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      Transform.scale(
                                        scale: 0.7 + t * 0.9,
                                        child: Container(
                                          width: 18,
                                          height: 18,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.white.withValues(
                                                alpha: (1 - t) * 0.65,
                                              ),
                                              width: 1.5,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Container(
                                        width: 7,
                                        height: 7,
                                        decoration: const BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        widget.release.title,
                        style: ShadowTheme.heroFont(
                          size: 26,
                          color: Colors.white,
                          height: 1.05,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    "WHAT'S NEW",
                    style: ShadowTheme.badgeFont(
                      size: 10.5,
                      letterSpacing: 1.3,
                      color: ShadowTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 160),
                    child: SingleChildScrollView(
                      child: Text(
                        widget.release.notes,
                        style: ShadowTheme.bodyFont(
                          size: 13.5,
                          color: ShadowTheme.textPrimary,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ),
                  if (downloading) ...[
                    const SizedBox(height: 16),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: progress > 0 ? progress : null,
                        minHeight: 7,
                        backgroundColor: ShadowTheme.surfaceElevated,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          ShadowTheme.signalRed,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      progress > 0
                          ? (widget.release.isPlayStoreUpdate
                              ? 'Downloading via Google Play… ${(progress * 100).round()}%'
                              : 'Downloading in background… ${(progress * 100).round()}%')
                          : (widget.release.isPlayStoreUpdate
                              ? 'Connecting to Google Play…'
                              : 'Connecting…'),
                      textAlign: TextAlign.center,
                      style: ShadowTheme.monoFont(
                        size: 12,
                        color: ShadowTheme.textSecondary,
                      ),
                    ),
                  ],
                  if (readyToRestart && !downloading) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: ShadowTheme.fitnessLime.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: ShadowTheme.fitnessLime.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.check_circle_rounded,
                            size: 18,
                            color: ShadowTheme.fitnessLime,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Downloaded! Tap Restart & Install to finish.',
                              style: ShadowTheme.bodyFont(
                                size: 12.5,
                                color: ShadowTheme.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      error,
                      style: ShadowTheme.bodyFont(
                        size: 12.5,
                        color: ShadowTheme.signalRed,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(context).pop(),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: ShadowTheme.textSecondary,
                            side: BorderSide(color: ShadowTheme.border),
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: Text(downloading ? 'Hide' : 'Later'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          onPressed: downloading ? null : _startUpdate,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: ShadowTheme.signalRed,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          icon: const Icon(
                            Icons.system_update_rounded,
                            size: 18,
                          ),
                          label: Text(
                            readyToRestart
                                ? 'Restart & Install'
                                : downloading
                                    ? 'Updating…'
                                    : 'Update Now',
                            style: ShadowTheme.buttonFont(size: 15),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
        );
      },
    );
  }
}
