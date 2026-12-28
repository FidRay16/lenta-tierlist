import 'package:flutter/material.dart';
import 'ui/tier_list_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LentaTierListApp());
}

class LentaTierListApp extends StatelessWidget {
  const LentaTierListApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Тир-лист шоколада Lenta',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0F1115),
        colorScheme: const ColorScheme.dark(
          surface: Color(0xFF171A21),
          primary: Color(0xFF22C55E),
          secondary: Color(0xFF84CC16),
          error: Color(0xFFEF4444),
        ),
        cardColor: const Color(0xFF1D212B),
        dividerColor: const Color(0xFF2A303E),
        useMaterial3: true,
      ),
      home: const TierListScreen(),
    );
  }
}
