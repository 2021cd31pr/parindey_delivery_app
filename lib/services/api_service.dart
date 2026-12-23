import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';

class ApiService {
  static const String baseUrl = 'https://parindey-production.up.railway.app';
  static const Duration timeoutDuration = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 20);

  static StreamController<Map<String, dynamic>>? _sseController;
  static String? _activeSsePhone;
  static bool _isSseActive = false;

  // 1. Resolve & rewrite image URLs
  static String resolveImageUrl(String? rawUrl, {int? width}) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return '';
    String url = rawUrl.trim();

    if (url.contains('onrender.com')) {
      url = url.replaceAll(RegExp(r'https?://[a-zA-Z0-9.-]*onrender\.com'), baseUrl);
    } else if (url.startsWith('/')) {
      url = '$baseUrl$url';
    }

    if (width != null && width > 0) {
      if (url.contains('?')) {
        url = '$url&w=$width';
      } else {
        url = '$url?w=$width';
      }
    }
    return url;
  }

  static Future<Map<String, String>> _getHeaders() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('auth_token') ?? prefs.getString('accessToken') ?? prefs.getString('token');
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  // 2. Auth & Onboarding

  // POST /api/v1/delivery/send-otp
  static Future<Map<String, dynamic>> sendOtp(String phone) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/send-otp');
    try {
      final headers = await _getHeaders();
      final response = await http
          .post(url, headers: headers, body: jsonEncode({'phone': phone}))
          .timeout(timeoutDuration);

      final data = jsonDecode(response.body);
      return {
        'success': response.statusCode >= 200 && response.statusCode < 300,
        'message': data is Map ? (data['message'] ?? 'OTP sent') : 'OTP sent',
        'data': data,
      };
    } catch (e) {
      return {'success': false, 'message': 'Network timeout or error: $e'};
    }
  }

  // POST /api/v1/delivery/signup/send-otp (Optional, defaults to standard OTP if 404)
  static Future<Map<String, dynamic>> sendSignupOtp(String phone) async {
    try {
      final headers = await _getHeaders();
      final url = Uri.parse('$baseUrl/api/v1/delivery/signup/send-otp');
      var response = await http.post(url, headers: headers, body: jsonEncode({'phone': phone})).timeout(timeoutDuration);
      
      // Fallback to regular send-otp if specialized signup endpoint doesn't exist
      if (response.statusCode == 404) {
        response = await http.post(Uri.parse('$baseUrl/api/v1/delivery/send-otp'), headers: headers, body: jsonEncode({'phone': phone})).timeout(timeoutDuration);
      }

      final data = jsonDecode(response.body);
      return {
        'success': response.statusCode >= 200 && response.statusCode < 300,
        'message': data is Map ? (data['message'] ?? 'OTP sent') : 'OTP sent',
      };
    } catch (e) {
      return {'success': false, 'message': 'Network timeout or error: $e'};
    }
  }

  // POST /api/v1/delivery/login-otp
  static Future<Map<String, dynamic>> loginWithOtp(String phone, String otp) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/login-otp');
    try {
      final headers = await _getHeaders();
      final response = await http
          .post(url, headers: headers, body: jsonEncode({'phone': phone, 'otp': otp}))
          .timeout(timeoutDuration);

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('partner_phone', phone);

        if (data is Map) {
          if (data.containsKey('accessToken')) {
            await prefs.setString('accessToken', data['accessToken'].toString());
            await prefs.setString('auth_token', data['accessToken'].toString());
          } else if (data.containsKey('token')) {
            await prefs.setString('auth_token', data['token'].toString());
          }

          if (data.containsKey('refreshToken')) {
            await prefs.setString('refreshToken', data['refreshToken'].toString());
          }

          if (data.containsKey('partner') && data['partner'] is Map) {
            final partner = data['partner'] as Map;
            if (partner.containsKey('name')) {
              await prefs.setString('partner_name', partner['name'].toString());
            }
            if (partner.containsKey('id')) {
              await prefs.setString('partner_id', partner['id'].toString());
            }
          }
        }
        return {'success': true, 'data': data};
      } else {
        return {
          'success': false,
          'message': data is Map ? (data['message'] ?? data['error'] ?? 'Login failed.') : 'Login failed.',
          'statusCode': response.statusCode,
        };
      }
    } catch (e) {
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  // POST /api/v1/delivery/signup
  static Future<Map<String, dynamic>> signup({
    required String name,
    required String phone,
    required String cityId,
    required String vehicleNumber,
    required String drivingLicenseNumber,
    required int age,
    required String otp,
  }) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/signup');
    final payload = {
      'name': name,
      'phone': phone,
      'cityId': cityId,
      'vehicleNumber': vehicleNumber,
      'drivingLicenseNumber': drivingLicenseNumber,
      'age': age,
      'otp': otp,
    };

    try {
      final headers = await _getHeaders();
      final response = await http
          .post(url, headers: headers, body: jsonEncode(payload))
          .timeout(timeoutDuration);

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('partner_phone', phone);
        await prefs.setString('partner_name', name);

        if (data is Map) {
          if (data.containsKey('accessToken')) {
            await prefs.setString('accessToken', data['accessToken'].toString());
            await prefs.setString('auth_token', data['accessToken'].toString());
          }
          if (data.containsKey('refreshToken')) {
            await prefs.setString('refreshToken', data['refreshToken'].toString());
          }
        }
        return {'success': true, 'data': data};
      } else {
        return {
          'success': false,
          'message': data is Map ? (data['message'] ?? data['error'] ?? 'Registration failed.') : 'Registration failed.',
        };
      }
    } catch (e) {
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  // 3. Rider Profile, Online Toggle & Live GPS

  // GET /api/v1/delivery/profile?phone=...
  static Future<Map<String, dynamic>?> getProfile(String phone) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/profile?phone=${Uri.encodeQueryComponent(phone)}');
    try {
      final headers = await _getHeaders();
      final response = await http.get(url, headers: headers).timeout(receiveTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final data = jsonDecode(response.body);
        return data is Map<String, dynamic> ? data : null;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // PATCH /api/v1/delivery/availability?phone=...&available=true|false
  static Future<bool> updateAvailability(String phone, bool isAvailable) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/availability?phone=${Uri.encodeQueryComponent(phone)}&available=$isAvailable');
    try {
      final headers = await _getHeaders();
      final response = await http
          .patch(
            url,
            headers: headers,
            body: jsonEncode({
              'phone': phone,
              'isAvailable': isAvailable,
              'available': isAvailable,
            }),
          )
          .timeout(timeoutDuration);
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  // PATCH /api/v1/delivery/location
  static Future<bool> updateLocation(String phone, double latitude, double longitude) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/location');
    try {
      final headers = await _getHeaders();
      final response = await http
          .patch(
            url,
            headers: headers,
            body: jsonEncode({
              'phone': phone,
              'latitude': latitude,
              'longitude': longitude,
            }),
          )
          .timeout(timeoutDuration);
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  // 4. Assigned Orders & Status Progression

  // GET /api/v1/delivery/orders?phone=...&page=...&size=... (Parallel multi-page fetch)
  static Future<List<OrderModel>?> getAssignedOrders(String phone) async {
    final ordersMap = <String, OrderModel>{};
    try {
      final headers = await _getHeaders();
      final firstUri = Uri.parse('$baseUrl/api/v1/delivery/orders').replace(
        queryParameters: {'phone': phone, 'page': '0', 'size': '100'},
      );
      final response = await http.get(firstUri, headers: headers).timeout(receiveTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) return null;

      final data = jsonDecode(response.body);
      List list = [];
      int totalPages = 1;

      if (data is List) {
        list = data;
      } else if (data is Map && data.containsKey('content') && data['content'] is List) {
        list = data['content'] as List;
        totalPages = (data['totalPages'] as num?)?.toInt() ?? 1;
      }

      for (final row in list.whereType<Map<String, dynamic>>()) {
        final order = OrderModel.fromJson(row);
        ordersMap[order.id] = order;
      }

      final headerPages = int.tryParse(response.headers['x-total-pages'] ?? '');
      if (headerPages != null && headerPages > 0) {
        totalPages = headerPages;
      }

      if (totalPages > 1) {
        final futures = <Future<http.Response>>[];
        for (var page = 1; page < totalPages && page < 5; page++) {
          final uri = Uri.parse('$baseUrl/api/v1/delivery/orders').replace(
            queryParameters: {'phone': phone, 'page': '$page', 'size': '100'},
          );
          futures.add(http.get(uri, headers: headers).timeout(receiveTimeout));
        }
        final responses = await Future.wait(futures);
        for (final res in responses) {
          if (res.statusCode >= 200 && res.statusCode < 300) {
            final pageData = jsonDecode(res.body);
            List pageList = pageData is List ? pageData : (pageData['content'] ?? []);
            for (final row in pageList.whereType<Map<String, dynamic>>()) {
              final order = OrderModel.fromJson(row);
              ordersMap[order.id] = order;
            }
          }
        }
      }
      return ordersMap.values.toList();
    } catch (_) {
      return null;
    }
  }

  // GET /api/v1/delivery/orders/{orderId}
  static Future<OrderModel?> getOrderDetails(String orderId) async {
    if (orderId.isEmpty) return null;

    final url = Uri.parse('$baseUrl/api/v1/delivery/orders/$orderId');
    final headers = await _getHeaders();

    try {
      final response = await http.get(url, headers: headers).timeout(receiveTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        Map<String, dynamic> data = {};
        if (decoded is Map<String, dynamic>) {
          if (decoded.containsKey('data') && decoded['data'] is Map<String, dynamic>) {
            data = decoded['data'] as Map<String, dynamic>;
          } else {
            data = decoded;
          }
        }
        if (data.isNotEmpty) {
          return OrderModel.fromJson(data);
        }
      }
    } catch (_) {}
    return null;
  }

  // POST /api/v1/delivery/orders/{orderId}/accept
  static Future<Map<String, dynamic>> acceptOrder(String orderId, String phone) async {
    if (orderId.isEmpty) {
      return {'success': false, 'message': 'Invalid Order ID'};
    }
    final encodedPhone = Uri.encodeQueryComponent(phone);
    final url = Uri.parse('$baseUrl/api/v1/delivery/orders/$orderId/accept?phone=$encodedPhone');
    try {
      final headers = await _getHeaders();
      final response = await http
          .post(url, headers: headers, body: jsonEncode({'phone': phone}))
          .timeout(timeoutDuration);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        OrderModel? order;
        if (decoded is Map<String, dynamic>) {
          order = OrderModel.fromJson(decoded);
        }
        return {
          'success': true,
          'order': order,
          'message': 'Delivery accepted! Proceed to restaurant for pickup.',
        };
      }
      String msg = 'Could not accept order (HTTP ${response.statusCode})';
      try {
        final data = jsonDecode(response.body);
        if (data is Map) {
          msg = (data['message'] ?? data['error'] ?? msg).toString();
        }
      } catch (_) {}
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': msg,
      };
    } catch (e) {
      return {'success': false, 'message': 'Network error accepting order: $e'};
    }
  }

  // POST /api/v1/delivery/orders/{orderId}/decline
  static Future<Map<String, dynamic>> declineOrder(
    String orderId,
    String phone, {
    String reason = 'DECLINED',
  }) async {
    if (orderId.isEmpty) {
      return {'success': false, 'message': 'Invalid Order ID'};
    }
    final encodedPhone = Uri.encodeQueryComponent(phone);
    final encodedReason = Uri.encodeQueryComponent(reason);
    final url = Uri.parse('$baseUrl/api/v1/delivery/orders/$orderId/decline?phone=$encodedPhone&reason=$encodedReason');
    try {
      final headers = await _getHeaders();
      final response = await http
          .post(
            url,
            headers: headers,
            body: jsonEncode({'phone': phone, 'reason': reason}),
          )
          .timeout(timeoutDuration);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return {
          'success': true,
          'message': 'Delivery offer declined.',
        };
      }
      String msg = 'Could not decline order (HTTP ${response.statusCode})';
      try {
        final data = jsonDecode(response.body);
        if (data is Map) {
          msg = (data['message'] ?? data['error'] ?? msg).toString();
        }
      } catch (_) {}
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': msg,
      };
    } catch (e) {
      return {'success': false, 'message': 'Network error declining order: $e'};
    }
  }

  // 5. Doorstep Razorpay UPI Payment Collection

  // POST /api/v1/payments/razorpay/doorstep/{orderId}
  static Future<Map<String, dynamic>> createDoorstepRazorpayQr(String orderId, {String? otp}) async {
    final url = Uri.parse('$baseUrl/api/v1/payments/razorpay/doorstep/$orderId');
    try {
      final headers = await _getHeaders();
      final body = jsonEncode({
        if (otp != null && otp.isNotEmpty) 'otp': otp,
        if (otp != null && otp.isNotEmpty) 'deliveryOtp': otp,
      });
      final response = await http.post(url, headers: headers, body: body).timeout(timeoutDuration);
      final data = jsonDecode(response.body);
      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;

      if (data is Map<String, dynamic>) {
        return {
          ...data,
          'success': isSuccess,
          if (!isSuccess) 'message': data['message'] ?? data['error'] ?? 'Could not generate Razorpay QR',
        };
      }
      return {'success': isSuccess, 'data': data};
    } catch (e) {
      return {'success': false, 'message': 'Network error generating Razorpay QR: $e'};
    }
  }

  // POST /api/v1/payments/razorpay/doorstep/{orderId}/refresh
  static Future<Map<String, dynamic>> refreshDoorstepRazorpayQr(String orderId) async {
    final url = Uri.parse('$baseUrl/api/v1/payments/razorpay/doorstep/$orderId/refresh');
    try {
      final headers = await _getHeaders();
      final response = await http.post(url, headers: headers).timeout(timeoutDuration);
      final data = jsonDecode(response.body);
      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;

      if (data is Map<String, dynamic>) {
        return {
          ...data,
          'success': isSuccess,
        };
      }
      return {'success': isSuccess, 'data': data};
    } catch (e) {
      return {'success': false, 'message': 'Network error refreshing QR: $e'};
    }
  }

  // POST /api/v1/delivery/orders/{orderId}/verify-delivery-otp
  static Future<Map<String, dynamic>> verifyDeliveryOtp(String orderId, String otp) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/orders/$orderId/verify-delivery-otp');
    try {
      final headers = await _getHeaders();
      final response = await http
          .post(url, headers: headers, body: jsonEncode({'otp': otp, 'deliveryOtp': otp}))
          .timeout(timeoutDuration);

      final data = jsonDecode(response.body);
      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;

      if (data is Map<String, dynamic>) {
        return {
          ...data,
          'success': isSuccess,
          if (!isSuccess) 'message': data['message'] ?? data['error'] ?? 'Invalid 4-digit Delivery OTP',
        };
      }
      return {'success': isSuccess, 'data': data};
    } catch (e) {
      return {'success': false, 'message': 'Network error verifying OTP: $e'};
    }
  }

  // PATCH /api/v1/delivery/orders/{orderId}/status
  static Future<Map<String, dynamic>> updateOrderStatus(
    String orderId,
    String status, {
    String? otp,
    bool? paymentCollected,
  }) async {
    if (orderId.isEmpty) {
      return {'success': false, 'message': 'Invalid Order ID'};
    }

    final url = Uri.parse('$baseUrl/api/v1/delivery/orders/$orderId/status');
    final headers = await _getHeaders();

    final Map<String, dynamic> payload = {
      'status': status,
      if (paymentCollected != null) 'paymentCollected': paymentCollected,
      if (otp != null && otp.trim().isNotEmpty) ...{
        'otp': otp.trim(),
        'deliveryOtp': otp.trim(),
      },
    };

    try {
      final response = await http.patch(url, headers: headers, body: jsonEncode(payload)).timeout(timeoutDuration);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return {
          'success': true,
          'message': 'Order status updated to ${status == "DELIVERED" ? "Delivered" : status} successfully!',
        };
      }
      String msg = 'Failed to update order status';
      try {
        final data = jsonDecode(response.body);
        if (data is Map) {
          msg = (data['message'] ?? data['error'] ?? msg).toString();
        }
      } catch (_) {}
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': msg,
      };
    } catch (e) {
      return {'success': false, 'message': 'Network error updating status: $e'};
    }
  }

  // 6. In-App Notifications & Managed Single-Stream SSE Connection

  // GET /api/v1/notifications?recipientType=DELIVERY_PARTNER&recipientId=<phone>
  static Future<List<Map<String, dynamic>>> getNotifications(String phone) async {
    final url = Uri.parse('$baseUrl/api/v1/notifications?recipientType=DELIVERY_PARTNER&recipientId=${Uri.encodeQueryComponent(phone)}');
    try {
      final headers = await _getHeaders();
      final response = await http.get(url, headers: headers).timeout(receiveTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        List list = decoded is List ? decoded : (decoded['data'] ?? decoded['notifications'] ?? []);
        return list.whereType<Map<String, dynamic>>().toList();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  // GET /api/v1/notifications/unread-count?recipientType=DELIVERY_PARTNER&recipientId=<phone>
  static Future<int> getUnreadNotificationCount(String phone) async {
    final url = Uri.parse('$baseUrl/api/v1/notifications/unread-count?recipientType=DELIVERY_PARTNER&recipientId=${Uri.encodeQueryComponent(phone)}');
    try {
      final headers = await _getHeaders();
      final response = await http.get(url, headers: headers).timeout(timeoutDuration);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded.containsKey('count')) {
          return int.tryParse(decoded['count'].toString()) ?? 0;
        } else if (decoded is int) {
          return decoded;
        } else if (decoded is String) {
          return int.tryParse(decoded) ?? 0;
        }
      }
      return 0;
    } catch (_) {
      return 0;
    }
  }

  // PATCH /api/v1/notifications/{id}/read
  static Future<bool> markNotificationRead(String notificationId) async {
    final url = Uri.parse('$baseUrl/api/v1/notifications/$notificationId/read');
    try {
      final headers = await _getHeaders();
      final response = await http.patch(url, headers: headers).timeout(timeoutDuration);
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  // PATCH /api/v1/notifications/mark-all-read?recipientType=DELIVERY_PARTNER&recipientId=<phone>
  static Future<bool> markAllNotificationsRead(String phone) async {
    final url = Uri.parse('$baseUrl/api/v1/notifications/mark-all-read?recipientType=DELIVERY_PARTNER&recipientId=${Uri.encodeQueryComponent(phone)}');
    try {
      final headers = await _getHeaders();
      final response = await http.patch(url, headers: headers).timeout(timeoutDuration);
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  // POST /api/v1/notifications/fcm-token
  static Future<bool> registerFcmToken(String phone, String fcmToken) async {
    final url = Uri.parse('$baseUrl/api/v1/notifications/fcm-token');
    try {
      final headers = await _getHeaders();
      final body = jsonEncode({
        'userId': phone,
        'userType': 'DELIVERY_PARTNER',
        'recipientId': phone,
        'recipientType': 'DELIVERY_PARTNER',
        'fcmToken': fcmToken,
        'deviceType': 'ANDROID',
      });
      final response = await http.post(url, headers: headers, body: body).timeout(timeoutDuration);
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  // Managed single-stream SSE Connection
  static Stream<Map<String, dynamic>> connectNotificationSse(String phone) {
    if (_sseController != null && _activeSsePhone == phone && !_sseController!.isClosed) {
      return _sseController!.stream;
    }

    _isSseActive = false;
    _sseController?.close();
    _sseController = StreamController<Map<String, dynamic>>.broadcast();
    _activeSsePhone = phone;
    _isSseActive = true;

    _startSseLoop(phone, _sseController!);
    return _sseController!.stream;
  }

  static void _startSseLoop(String phone, StreamController<Map<String, dynamic>> controller) async {
    var attempt = 0;
    while (_isSseActive && !controller.isClosed && _activeSsePhone == phone) {
      final url = Uri.parse('$baseUrl/api/v1/notifications/stream?recipientType=DELIVERY_PARTNER&recipientId=${Uri.encodeQueryComponent(phone)}');
      final client = http.Client();

      try {
        final headers = await _getHeaders();
        headers['Accept'] = 'text/event-stream';

        final request = http.Request('GET', url);
        request.headers.addAll(headers);

        final response = await client.send(request);

        if (response.statusCode >= 200 && response.statusCode < 300) {
          attempt = 0;
          String currentEvent = 'NOTIFICATION';

          await for (final line in response.stream.transform(utf8.decoder).transform(const LineSplitter())) {
            if (!_isSseActive || controller.isClosed || _activeSsePhone != phone) {
              client.close();
              return;
            }

            if (line.startsWith('event:')) {
              currentEvent = line.substring(6).trim();
            } else if (line.startsWith('data:')) {
              final dataStr = line.substring(5).trim();
              if (dataStr.isNotEmpty) {
                try {
                  final json = jsonDecode(dataStr);
                  if (json is Map<String, dynamic>) {
                    json['eventType'] = currentEvent;
                    if (!controller.isClosed) {
                      controller.add(json);
                    }
                  } else {
                    if (!controller.isClosed) {
                      controller.add({'eventType': currentEvent, 'message': dataStr});
                    }
                  }
                } catch (_) {
                  if (!controller.isClosed) {
                    controller.add({'eventType': currentEvent, 'message': dataStr});
                  }
                }
              }
            }
          }
        }
      } catch (_) {
        // Retry on error
      } finally {
        client.close();
      }

      if (!_isSseActive || controller.isClosed || _activeSsePhone != phone) {
        return;
      }

      attempt++;
      final delaySec = (1 << attempt).clamp(2, 30);
      await Future.delayed(Duration(seconds: delaySec));
    }
  }

  static void stopSse() {
    _isSseActive = false;
    _activeSsePhone = null;
    _sseController?.close();
    _sseController = null;
  }

  // 7. Rider Earnings / Payout Summary

  // GET /api/v1/admin/accounting/riders/by-phone?phone=<riderPhone>
  static Future<Map<String, dynamic>?> getRiderEarningsByPhone(String phone) async {
    final url = Uri.parse('$baseUrl/api/v1/admin/accounting/riders/by-phone?phone=${Uri.encodeQueryComponent(phone)}');
    try {
      final headers = await _getHeaders();
      final response = await http.get(url, headers: headers).timeout(receiveTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        if (decoded is! Map<String, dynamic>) return null;
        final summary = decoded['summary'];
        if (summary is! Map<String, dynamic>) return null;
        return {
          'totalDeliveries': summary['deliveredOrders'],
          'totalEarnings': summary['lifetimeEarnedPayout'],
          'inProgressEarnings': summary['activeInProgressPayout'],
          'paidEarnings': summary['lifetimePaidToRider'],
          'pendingEarnings': summary['lifetimePendingAmountToGive'],
        };
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // GET /api/v1/delivery/wallet
  static Future<Map<String, dynamic>> getCodWallet() async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/wallet');
    try {
      final headers = await _getHeaders();
      final response = await http.get(url, headers: headers).timeout(receiveTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        return decoded is Map<String, dynamic> ? decoded : {};
      }
      return {};
    } catch (_) {
      return {};
    }
  }

  // GET /api/cities
  static Future<List<CityModel>> getCities() async {
    final url = Uri.parse('$baseUrl/api/cities');
    try {
      final headers = await _getHeaders();
      final response = await http.get(url, headers: headers).timeout(receiveTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        List dynamicList = [];
        if (decoded is List) {
          dynamicList = decoded;
        } else if (decoded is Map) {
          dynamicList = decoded['data'] ?? decoded['cities'] ?? [];
        }
        return dynamicList.whereType<Map<String, dynamic>>().map((item) => CityModel.fromJson(item)).toList();
      }
      return [];
    } catch (_) {
      return [];
    }
  }
}
