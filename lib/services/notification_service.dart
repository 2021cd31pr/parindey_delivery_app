import 'dart:async';
import 'dart:io' show Platform;
import 'dart:typed_data';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import 'api_service.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
}

class NotificationService {
  static final FlutterLocalNotificationsPlugin _localNotifications = FlutterLocalNotificationsPlugin();
  static const MethodChannel _alarmChannel = MethodChannel('com.parindey.parindey_patner/rider_alarm');
  static StreamController<RemoteMessage>? _messageController;

  static const Set<String> _resolutionStatuses = {
    'OUT_FOR_PICKUP',
    'REACHED_RESTAURANT',
    'OUT_FOR_DELIVERY',
    'ARRIVED_AT_CUSTOMER',
    'DELIVERED',
    'CANCELLED',
    'OFFER_EXPIRED',
    'RIDER_DECLINED',
  };

  static Stream<RemoteMessage>? get onMessageStream => _messageController?.stream;

  static Future<void> initialize() async {
    _messageController = StreamController<RemoteMessage>.broadcast();

    try {
      await Firebase.initializeApp();
    } catch (_) {}

    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

    // Initialize Local Notifications
    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(android: androidSettings);

    await _localNotifications.initialize(initSettings);

    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

    // Standard High-Priority Alerts Channel
    const androidChannel = AndroidNotificationChannel(
      'parindey_rider_alerts',
      'Parindey Rider Alerts',
      description: 'High-priority notifications for new delivery task assignments, pickup ready alerts, and payout confirmations',
      importance: Importance.max,
      playSound: true,
      enableVibration: true,
    );
    await androidPlugin?.createNotificationChannel(androidChannel);

    // Urgent Siren Channel
    final sirenChannel = AndroidNotificationChannel(
      'parindey_rider_siren_v1',
      'Urgent Delivery Siren',
      description: 'Loud continuous siren for new 30-second delivery offers',
      importance: Importance.max,
      playSound: true,
      sound: const RawResourceAndroidNotificationSound('rider_siren'),
      audioAttributesUsage: AudioAttributesUsage.alarm,
      enableVibration: true,
      vibrationPattern: Int64List.fromList([0, 700, 350, 700]),
    );
    await androidPlugin?.createNotificationChannel(sirenChannel);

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

      final status = (message.data['status'] ?? message.data['type'] ?? '')
          .toString()
          .trim()
          .toUpperCase();
      final orderId = message.data['orderId']?.toString().trim() ?? '';
      final notification = message.notification;
      final title = notification?.title ??
          message.data['title']?.toString() ??
          'New Delivery Task Assigned! \u{1F6F5}';
      final body = notification?.body ??
          message.data['body']?.toString() ??
          message.data['message']?.toString() ??
          'Check your assigned orders';

      if (status == 'RIDER_ASSIGNED') {
        final expiryMs = int.tryParse(message.data['offerExpiresAtEpochMs']?.toString() ?? '') ?? 0;
        if (expiryMs == 0 || expiryMs > DateTime.now().millisecondsSinceEpoch) {
          startSirenForOffer(
            orderId: orderId,
            title: title,
            body: body,
            offerExpiresAtEpochMs: expiryMs > 0 ? expiryMs : null,
          );
        }
        return;
      }

      if (_resolutionStatuses.contains(status)) {
        resolveOffer(orderId);
      }

      showLocalNotification(
        title: title,
        body: body,
      );
    });

    // Token refresh listener
    FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
      final prefs = await SharedPreferences.getInstance();
      final phone = prefs.getString('partner_phone');
      if (phone != null && phone.isNotEmpty) {
        await ApiService.registerFcmToken(phone, newToken);
      }
    });

    // Register token on startup if logged in
    registerTokenForLoggedInUser();
  }

  static Future<void> startSirenForOffer({
    required String orderId,
    String? title,
    String? body,
    int? offerExpiresAtEpochMs,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _alarmChannel.invokeMethod('startSiren', {
        'orderId': orderId,
        'title': title ?? 'New Delivery Request! (30s)',
        'body': body ?? 'Accept within 30 seconds or it will be declined automatically.',
        if (offerExpiresAtEpochMs != null) 'offerExpiresAtEpochMs': offerExpiresAtEpochMs,
      });
    } catch (_) {}
  }

  static Future<void> resolveOffer(String orderId) async {
    if (!Platform.isAndroid) return;
    try {
      await _alarmChannel.invokeMethod('resolveOffer', {'orderId': orderId});
    } catch (_) {}
  }

  static Future<void> stopSiren() async {
    if (!Platform.isAndroid) return;
    try {
      await _alarmChannel.invokeMethod('stopSiren');
    } catch (_) {}
  }

  static Future<void> syncPendingOffers(List<OrderModel> orders) async {
    if (!Platform.isAndroid) return;
    final pendingOrders = orders.where((o) => o.isPendingAcceptance).toList();
    final activeIds = pendingOrders
        .where((o) => !o.hasTimedOffer || o.remainingOfferSeconds > 0)
        .map((o) => o.id)
        .toList();

    try {
      await _alarmChannel.invokeMethod('syncPendingOffers', {'orderIds': activeIds});
    } catch (_) {}

    if (activeIds.isNotEmpty) {
      final first = pendingOrders.firstWhere((o) => activeIds.contains(o.id));
      final expiryMs = first.riderOfferExpiresAtDate?.millisecondsSinceEpoch;
      await startSirenForOffer(
        orderId: first.id,
        title: 'New Delivery Request ${first.orderNumber}!',
        body: '${first.restaurantName} -> ${first.customerAddress}',
        offerExpiresAtEpochMs: expiryMs,
      );
    }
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

  static Future<void> showLocalNotification({
    required String title,
    required String body,
  }) async {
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
  }
}