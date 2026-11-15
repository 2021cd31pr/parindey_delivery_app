import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';

class ApiService {
  static const String baseUrl = 'https://parindey-92zk.onrender.com';

  static Future<Map<String, String>> _getHeaders() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('auth_token') ?? prefs.getString('token');
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  // 1. POST /api/v1/delivery/login-otp
  static Future<Map<String, dynamic>> loginWithOtp(String phone, String otp) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/login-otp');
    try {
      final headers = await _getHeaders();
      final response = await http.post(
        url,
        headers: headers,
        body: jsonEncode({'phone': phone, 'otp': otp}),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (data is Map && (data.containsKey('token') || data.containsKey('accessToken'))) {
          final token = data['token'] ?? data['accessToken'];
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('auth_token', token.toString());
        }
        return {
          'success': true,
          'data': data,
        };
      } else {
        return {
          'success': false,
          'message': data is Map ? (data['message'] ?? data['error'] ?? 'Login failed. Check phone/OTP.') : 'Login failed.',
          'statusCode': response.statusCode,
        };
      }
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  // 2. POST /api/v1/delivery/signup
  static Future<Map<String, dynamic>> signup({
    required String name,
    required String phone,
    required dynamic cityId,
    required String vehicleNumber,
    required String drivingLicenseNumber,
    required int age,
  }) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/signup');
    final payload = {
      'name': name,
      'phone': phone,
      'cityId': cityId,
      'vehicleNumber': vehicleNumber,
      'drivingLicenseNumber': drivingLicenseNumber,
      'age': age,
    };

    try {
      final headers = await _getHeaders();
      final response = await http.post(
        url,
        headers: headers,
        body: jsonEncode(payload),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (data is Map && (data.containsKey('token') || data.containsKey('accessToken'))) {
          final token = data['token'] ?? data['accessToken'];
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('auth_token', token.toString());
        }
        return {
          'success': true,
          'data': data,
        };
      } else {
        return {
          'success': false,
          'message': data is Map ? (data['message'] ?? data['error'] ?? 'Registration failed.') : 'Registration failed.',
        };
      }
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  // 3. GET /api/v1/delivery/orders?phone=...
  static Future<List<OrderModel>> getAssignedOrders(String phone) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/orders?phone=$phone');
    try {
      final headers = await _getHeaders();
      final response = await http.get(url, headers: headers);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        List dynamicList = [];
        if (decoded is List) {
          dynamicList = decoded;
        } else if (decoded is Map) {
          dynamicList = decoded['data'] ?? decoded['orders'] ?? decoded['content'] ?? [];
        }
        return dynamicList.whereType<Map<String, dynamic>>().map((item) => OrderModel.fromJson(item)).toList();
      } else {
        return [];
      }
    } catch (e) {
      return [];
    }
  }

  // 4. GET /api/v1/delivery/orders/{id}
  static Future<OrderModel?> getOrderDetails(dynamic orderId) async {
    final urlsToTry = [
      Uri.parse('$baseUrl/api/v1/orders/$orderId'),
      Uri.parse('$baseUrl/api/v1/delivery/orders/$orderId'),
    ];

    final headers = await _getHeaders();

    for (final url in urlsToTry) {
      try {
        final response = await http.get(url, headers: headers);
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final decoded = jsonDecode(response.body);
          Map<String, dynamic> data = {};
          if (decoded is Map<String, dynamic>) {
            if (decoded.containsKey('data') && decoded['data'] is Map<String, dynamic>) {
              data = decoded['data'] as Map<String, dynamic>;
            } else {
              data = decoded;
            }
          } else if (decoded is List && decoded.isNotEmpty && decoded.first is Map<String, dynamic>) {
            data = decoded.first as Map<String, dynamic>;
          }
          if (data.isNotEmpty) {
            return OrderModel.fromJson(data);
          }
        }
      } catch (_) {}
    }
    return null;
  }

  // 5. PATCH /api/v1/orders/{orderId}/status (with fallback endpoints)
  static Future<Map<String, dynamic>> updateOrderStatus(dynamic orderId, String status, {dynamic restaurantId}) async {
    final headers = await _getHeaders();

    final urlsToTry = [
      Uri.parse('$baseUrl/api/v1/orders/$orderId/status'),
      Uri.parse('$baseUrl/api/v1/delivery/orders/$orderId/status'),
      if (restaurantId != null) Uri.parse('$baseUrl/api/v1/restaurants/$restaurantId/orders/$orderId/status'),
    ];

    final body = jsonEncode({'status': status});

    for (final url in urlsToTry) {
      try {
        final response = await http.patch(url, headers: headers, body: body);
        if (response.statusCode >= 200 && response.statusCode < 300) {
          return {
            'success': true,
            'message': 'Order marked as ${status == "DELIVERED" ? "Delivered" : status} successfully!',
          };
        } else if (response.statusCode != 404) {
          // Received non-404 error response from backend
          try {
            final data = jsonDecode(response.body);
            final msg = data['message'] ?? data['error'] ?? 'Failed to update order status';
            return {
              'success': false,
              'message': msg.toString(),
            };
          } catch (_) {
            return {
              'success': false,
              'message': 'Failed to update order status (HTTP ${response.statusCode})',
            };
          }
        }
      } catch (e) {
        // Try next URL or handle exception
      }
    }

    return {
      'success': false,
      'message': 'Failed to update order status. Please check your internet connection.',
    };
  }

  // 6. PATCH /api/v1/delivery/location
  static Future<bool> updateLocation(String phone, double latitude, double longitude) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/location');
    try {
      final headers = await _getHeaders();
      final response = await http.patch(
        url,
        headers: headers,
        body: jsonEncode({
          'phone': phone,
          'latitude': latitude,
          'longitude': longitude,
        }),
      );
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      return false;
    }
  }

  // 7. PATCH /api/v1/delivery/availability
  static Future<bool> updateAvailability(String phone, bool isAvailable) async {
    final url = Uri.parse('$baseUrl/api/v1/delivery/availability');
    try {
      final headers = await _getHeaders();
      final response = await http.patch(
        url,
        headers: headers,
        body: jsonEncode({
          'phone': phone,
          'isAvailable': isAvailable,
          'available': isAvailable,
        }),
      );
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      return false;
    }
  }

  // 8. GET /api/cities
  static Future<List<CityModel>> getCities() async {
    final url = Uri.parse('$baseUrl/api/cities');
    try {
      final headers = await _getHeaders();
      final response = await http.get(url, headers: headers);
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
      return _fallbackCities();
    } catch (e) {
      return _fallbackCities();
    }
  }

  static List<CityModel> _fallbackCities() {
    return [
      CityModel(id: 1, name: 'Mumbai', state: 'Maharashtra'),
      CityModel(id: 2, name: 'Delhi', state: 'Delhi'),
      CityModel(id: 3, name: 'Bengaluru', state: 'Karnataka'),
      CityModel(id: 4, name: 'Hyderabad', state: 'Telangana'),
      CityModel(id: 5, name: 'Pune', state: 'Maharashtra'),
    ];
  }
}
