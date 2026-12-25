import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'screens/splash_screen.dart';
import 'services/storage_manager.dart';
import 'theme/shadow_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GestureBinding.instance.resamplingEnabled = true;
  await StorageManager.checkAndHandleUpdate();
  runApp(const ShadowTagApp());
}

class ShadowTagApp extends StatelessWidget {
  const ShadowTagApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ShadowTag',
      debugShowCheckedModeBanner: false,
      theme: ShadowTheme.dark(),
      home: const SplashScreen(),
    );
  }
}
