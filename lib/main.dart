import 'package:flutter/material.dart';
import 'screens/login_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LiteonCheckinApp());
}

class LiteonCheckinApp extends StatelessWidget {
  const LiteonCheckinApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Check công LITEON',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00ACBB),
          primary: const Color(0xFF00ACBB),
        ),
        scaffoldBackgroundColor: const Color(0xFFF4F7F9),
      ),
      home: const LoginScreen(),
    );
  }
}
