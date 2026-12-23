import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'services/notification_service.dart';

void main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      debugPrint('Uncaught Flutter Error: ${details.exception}');
    };

    try {
      await NotificationService.initialize();
    } catch (e) {
      debugPrint('NotificationService initialize non-fatal error: $e');
    }

    String? partnerPhone;
    try {
      final prefs = await SharedPreferences.getInstance();
      partnerPhone = prefs.getString('partner_phone');
    } catch (e) {
      debugPrint('SharedPreferences read error: $e');
    }

    runApp(ParindeyPartnerApp(
      isLoggedIn: partnerPhone != null && partnerPhone.isNotEmpty,
      phone: partnerPhone ?? '',
    ));
  }, (error, stack) {
    debugPrint('Uncaught Async Error: $error\n$stack');
  });
}

class ParindeyPartnerApp extends StatelessWidget {
  final bool isLoggedIn;
  final String phone;

  const ParindeyPartnerApp({
    super.key,
    required this.isLoggedIn,
    required this.phone,
  });

  @override
  Widget build(BuildContext context) {
    const primaryGreen = Color(0xFF38B000);

    return MaterialApp(
      title: 'Parindey Delivery Partner',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: primaryGreen,
          primary: primaryGreen,
          secondary: Colors.green[800]!,
        ),
        appBarTheme: const AppBarTheme(
          elevation: 0,
          centerTitle: false,
          backgroundColor: primaryGreen,
          foregroundColor: Colors.white,
        ),
        cardTheme: CardThemeData(
          elevation: 2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      home: isLoggedIn ? HomeScreen(phone: phone) : const LoginScreen(),
    );
  }
}
