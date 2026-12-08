import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'services/notification_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.initialize();

  final prefs = await SharedPreferences.getInstance();
  final String? partnerPhone = prefs.getString('partner_phone');

  runApp(ParindeyPartnerApp(
    isLoggedIn: partnerPhone != null && partnerPhone.isNotEmpty,
    phone: partnerPhone ?? '',
  ));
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
    return MaterialApp(
      title: 'Parindey Partner',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepOrange,
          primary: Colors.deepOrange,
          secondary: Colors.amber,
        ),
        appBarTheme: const AppBarTheme(
          elevation: 0,
          centerTitle: false,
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
