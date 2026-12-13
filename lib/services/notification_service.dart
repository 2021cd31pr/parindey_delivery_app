import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import 'api_service.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
}

class NotificationService {
  static const MethodChannel _alarmChannel = MethodChannel('com.parindey.parindey_patner/rider_alarm');
  static final FlutterLocalNotificationsPlugin _localNotifications = FlutterLocalNotificationsPlugin();
  static StreamController<RemoteMessage>? _messageController;

  static Stream<RemoteMessage>? get onMessageStream => _messageController?.stream;

  static Future<void> initialize() async {
    _messageController = StreamController<RemoteMessage>.broadcast();

    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
    } catch (e) {
      debugPrint('Firebase.initializeApp error: $e');
    }

    try {
      // Initialize Local Notifications
      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidSettings);

      await _localNotifications.initialize(initSettings);

      // Create High-Priority Android Notification Channel (parindey_rider_alerts)
      const androidChannel = AndroidNotificationChannel(
        'parindey_rider_alerts',
        'Parindey Rider Alerts',
        description: 'High-priority notifications for new delivery task assignments, pickup ready alerts, and payout confirmations',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
      );

      await _localNotifications
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(androidChannel);
    } catch (e) {
      debugPrint('Local notifications init error: $e');
    }

    try {
      // Request notification permissions on Android 13+ / iOS
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );

      // Foreground message handler
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        _messageController?.add(message);

        final notification = message.notification;
        if (notification != null) {
          showLocalNotification(
            title: notification.title ?? 'New Delivery Task Assigned! 🛵',
            body: notification.body ?? 'You have a new delivery task update',
          );
        } else if (message.data.isNotEmpty) {
          final title = message.data['title']?.toString() ?? 'New Delivery Task Assigned! 🛵';
          final body = message.data['body']?.toString() ?? message.data['message']?.toString() ?? 'Check your assigned orders';
          showLocalNotification(
            title: title,
            body: body,
          );
        }
      });

      // Token refresh listener
      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
        final prefs = await SharedPreferences.getInstance();
        final phone = prefs.getString('partner_phone');
        if (phone != null && phone.isNotEmpty) {
          await ApiService.registerFcmToken(phone, newToken);
        }
      });
    } catch (e) {
      debugPrint('FirebaseMessaging handler init error: $e');
    }

    // Register token on startup if logged in
    registerTokenForLoggedInUser();
  }

  static Future<void> registerTokenForLoggedInUser() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final phone = prefs.getString('partner_phone');
      if (phone != null && phone.isNotEmpty) {
        final fcmToken = await FirebaseMessaging.instance.getToken();
        if (fcmToken != null && fcmToken.isNotEmpty) {
          await ApiService.registerFcmToken(phone, fcmToken);
        }
      }
    } catch (_) {}
  }

  static Future<void> startSiren({
    required String orderId,
    String? title,
    String? body,
    int? offerExpiresAtEpochMs,
  }) async {
    try {
      await _alarmChannel.invokeMethod('startSiren', {
        'orderId': orderId,
        'title': title,
        'body': body,
        'offerExpiresAtEpochMs': offerExpiresAtEpochMs ?? (DateTime.now().millisecondsSinceEpoch + 30000),
      });
    } catch (_) {}
  }

  static Future<void> syncPendingOffers(List<OrderModel> orders) async {
    try {
      final ids = orders.map((o) => o.id).toList();
      await _alarmChannel.invokeMethod('syncPendingOffers', {'orderIds': ids});
    } catch (_) {}
  }

  static Future<void> resolveOffer(String orderId) async {
    try {
      await _alarmChannel.invokeMethod('resolveOffer', {'orderId': orderId});
    } catch (_) {}
  }

  static Future<void> stopSiren() async {
    try {
      await _alarmChannel.invokeMethod('stopSiren');
    } catch (_) {}
  }

  static Future<void> triggerAlarmSound() async {
    await showLocalNotification(
      title: 'Order Offer Expired ⚠️',
      body: 'The 30-second order acceptance offer has expired. The order has been returned to pool.',
    );
  }

  static Future<void> showLocalNotification({
    required String title,
    required String body,
  }) async {
    try {
      const androidDetails = AndroidNotificationDetails(
        'parindey_rider_alerts',
        'Parindey Rider Alerts',
        channelDescription: 'High-priority notifications for new delivery task assignments, pickup ready alerts, and payout confirmations',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        icon: '@mipmap/ic_launcher',
      );

      const details = NotificationDetails(android: androidDetails);
      await _localNotifications.show(
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
        title,
        body,
        details,
      );
    } catch (_) {}
  }
}
