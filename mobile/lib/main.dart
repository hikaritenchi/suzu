import 'package:flutter/material.dart';

import 'services/suzu_controller.dart';
import 'ui/home_screen.dart';
import 'ui/theme/suzu_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = SuzuController();
  await controller.initialize();
  runApp(SuzuApp(controller: controller));
}

class SuzuApp extends StatelessWidget {
  const SuzuApp({super.key, required this.controller});

  final SuzuController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Suzu',
      debugShowCheckedModeBanner: false,
      theme: buildSuzuTheme(),
      home: SuzuHomeScreen(controller: controller),
    );
  }
}
