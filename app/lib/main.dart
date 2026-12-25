import 'package:flutter/material.dart';

import 'screens/splash_screen.dart';
import 'services/storage_manager.dart';
import 'services/update_service.dart';
import 'theme/shadow_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await StorageManager.checkAndHandleUpdate();
  } catch (_) {}
  try {
    await UpdateService.cleanupDownloadedUpdate();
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
    return MaterialApp(
      title: 'ShadowTag',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const _FluidScrollBehavior(),
      theme: ShadowTheme.dark(),
      home: const SplashScreen(),
    );
  }
}
