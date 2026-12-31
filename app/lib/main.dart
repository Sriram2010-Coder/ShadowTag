import 'package:flutter/material.dart';

import 'screens/splash_screen.dart';
import 'services/stats_service.dart';
import 'services/storage_manager.dart';
import 'services/update_service.dart';
import 'theme/shadow_theme.dart';
import 'widgets/update_sheet.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await StorageManager.checkAndHandleUpdate();
  } catch (_) {}
  try {
    await UpdateService.cleanupDownloadedUpdate();
  } catch (_) {}
  try {
    final savedTheme = await StatsService.getThemeId();
    ShadowTheme.themeNotifier.value = AppThemeId.fromWire(savedTheme);
  } catch (_) {}
  runApp(const ShadowTagApp());
}

class _FluidScrollBehavior extends MaterialScrollBehavior {
  const _FluidScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(
      parent: AlwaysScrollableScrollPhysics(),
    );
  }
}

class ShadowTagApp extends StatelessWidget {
  const ShadowTagApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppThemeId>(
      valueListenable: ShadowTheme.themeNotifier,
      builder: (_, themeId, __) => MaterialApp(
        navigatorKey: rootNavigatorKey,
        title: 'ShadowTag',
        debugShowCheckedModeBanner: false,
        scrollBehavior: const _FluidScrollBehavior(),
        theme: ShadowTheme.buildTheme(themeId),
        builder: (context, child) {
          return Stack(
            children: [
              if (child != null) child,
              ValueListenableBuilder<UpdateDownloadState>(
                valueListenable: UpdateService.downloadState,
                builder: (ctx, dl, _) {
                  if (!dl.isDownloading || dl.sheetVisible || dl.release == null) {
                    return const SizedBox.shrink();
                  }
                  final pct = (dl.progress * 100).round();
                  return Positioned(
                    top: MediaQuery.of(ctx).padding.top + 8,
                    left: 16,
                    right: 16,
                    child: Center(
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(99),
                          onTap: () {
                            final navCtx = rootNavigatorKey.currentContext;
                            if (navCtx != null && dl.release != null) {
                              showUpdateNotificationSheet(navCtx, dl.release!);
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: ShadowTheme.surface.withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: ShadowTheme.signalRed.withValues(alpha: 0.6),
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black45,
                                  blurRadius: 12,
                                  offset: Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    value: dl.progress > 0 ? dl.progress : null,
                                    strokeWidth: 2,
                                    color: ShadowTheme.signalRed,
                                  ),
                                ),
                                const SizedBox(width: 9),
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      dl.progress > 0
                                          ? 'Updating ${dl.release!.tagName} · $pct%'
                                          : 'Downloading ${dl.release!.tagName}…',
                                      style: ShadowTheme.badgeFont(
                                        size: 11,
                                        letterSpacing: 0.8,
                                        color: ShadowTheme.textPrimary,
                                      ),
                                    ),
                                    Text(
                                      "Tap to view what's changed",
                                      style: ShadowTheme.bodyFont(
                                        size: 10,
                                        color: ShadowTheme.textSecondary,
                                        height: 1.15,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          );
        },
        home: const SplashScreen(),
      ),
    );
  }
}
