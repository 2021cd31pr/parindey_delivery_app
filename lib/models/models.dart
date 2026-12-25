import '../services/api_service.dart';

class DeliveryPartnerModel {
  final int? id;
  final String name;
  final String phone;
  final String? cityId;
  final String? cityName;
  final String? vehicleNumber;
  final String? drivingLicenseNumber;
  final int? age;
  final bool isAvailable;
  final double? latitude;
  final double? longitude;
  final String? status;
  final String verificationStatus;

  DeliveryPartnerModel({
    this.id,
    required this.name,
    required this.phone,
    this.cityId,
    this.cityName,
    this.vehicleNumber,
    this.drivingLicenseNumber,
    this.age,
    this.isAvailable = true,
    this.latitude,
    this.longitude,
    this.status,
    this.verificationStatus = 'VERIFIED',
  });

  factory DeliveryPartnerModel.fromJson(Map<String, dynamic> json) {
    return DeliveryPartnerModel(
      id: json['id'] != null ? int.tryParse(json['id'].toString()) : null,
      name: json['name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      cityId: json['cityId']?.toString(),
      cityName: json['cityName']?.toString() ?? json['city']?.toString(),
      vehicleNumber: json['vehicleNumber']?.toString() ?? json['vehicle_number']?.toString(),
      drivingLicenseNumber: json['drivingLicenseNumber']?.toString() ?? json['driving_license_number']?.toString(),
      age: json['age'] != null ? int.tryParse(json['age'].toString()) : null,
      isAvailable: json['isAvailable'] == true || json['available'] == true || json['is_available'] == true,
      latitude: json['latitude'] != null ? double.tryParse(json['latitude'].toString()) : null,
      longitude: json['longitude'] != null ? double.tryParse(json['longitude'].toString()) : null,
      status: json['status']?.toString() ?? json['approvalStatus']?.toString(),
      verificationStatus: json['verificationStatus']?.toString().toUpperCase() ?? 'VERIFIED',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id != null) 'id': id,
      'name': name,
      'phone': phone,
      if (cityId != null) 'cityId': cityId,
      if (cityName != null) 'cityName': cityName,
      if (vehicleNumber != null) 'vehicleNumber': vehicleNumber,
      if (drivingLicenseNumber != null) 'drivingLicenseNumber': drivingLicenseNumber,
      if (age != null) 'age': age,
      'isAvailable': isAvailable,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (status != null) 'status': status,
    };
  }
}

class CityModel {
  final String id;
  final String name;
  final String? state;

  CityModel({
    required this.id,
    required this.name,
    this.state,
  });

  factory CityModel.fromJson(Map<String, dynamic> json) {
    return CityModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      state: json['state']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      if (state != null) 'state': state,
    };
  }
}

class OrderItemModel {
  final String? id;
  final String itemName;
  final int quantity;
  final double price;
  final String imageUrl;

  OrderItemModel({
    this.id,
    required this.itemName,
    required this.quantity,
    required this.price,
    this.imageUrl = '',
  });

  factory OrderItemModel.fromJson(Map<String, dynamic> json) {
    final rawImg = json['imageUrl']?.toString() ?? json['image']?.toString() ?? json['itemImage']?.toString();
    return OrderItemModel(
      id: json['id']?.toString() ?? json['uuid']?.toString(),
      itemName: json['itemName']?.toString() ?? json['name']?.toString() ?? json['foodName']?.toString() ?? json['title']?.toString() ?? 'Item',
      quantity: json['quantity'] != null ? (int.tryParse(json['quantity'].toString()) ?? 1) : 1,
      price: json['price'] != null ? (double.tryParse(json['price'].toString()) ?? 0.0) : 0.0,
      imageUrl: ApiService.resolveImageUrl(rawImg, width: 300),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id != null) 'id': id,
      'itemName': itemName,
      'quantity': quantity,
      'price': price,
      if (imageUrl.isNotEmpty) 'imageUrl': imageUrl,
    };
  }
}

class OrderModel {
  final String id; // UUID or String ID from Spring Boot
  final String orderNumber;
  final String customerName;
  final String customerPhone;
  final String customerAddress;
  final double? customerLatitude;
  final double? customerLongitude;
  final String restaurantName;
  final String restaurantPhone;
  final String restaurantAddress;
  final String restaurantImage;
  final String restaurantUpiId;
  final double? restaurantLatitude;
  final double? restaurantLongitude;
  final String status;
  final double totalAmount;
  final double? riderPay;
  final DateTime? riderOfferExpiresAt;
  final int _clockOffset;
  final double? pickupDistanceKm;
  final double? dropDistanceKm;
  final int? pickupEtaMinutes;
  final String paymentMethod;
  final String paymentStatus;
  final String createdAt;
  final List<OrderItemModel> items;
  final int _remainingOfferSecondsOverride;
  final bool _isPendingAcceptanceOverride;

  OrderModel({
    required this.id,
    required this.orderNumber,
    required this.customerName,
    required this.customerPhone,
    required this.customerAddress,
    this.customerLatitude,
    this.customerLongitude,
    required this.restaurantName,
    required this.restaurantPhone,
    required this.restaurantAddress,
    this.restaurantImage = '',
    this.restaurantUpiId = '',
    this.restaurantLatitude,
    this.restaurantLongitude,
    required this.status,
    required this.totalAmount,
    this.riderPay,
    this.riderOfferExpiresAt,
    int clockOffset = 0,
    this.pickupDistanceKm,
    this.dropDistanceKm,
    this.pickupEtaMinutes,
    required this.paymentMethod,
    required this.paymentStatus,
    required this.createdAt,
    required this.items,
    int remainingOfferSeconds = -1,
    bool isPendingAcceptance = false,
  })  : _clockOffset = clockOffset,
        _remainingOfferSecondsOverride = remainingOfferSeconds,
        _isPendingAcceptanceOverride = isPendingAcceptance;

  bool get isPendingAcceptance {
    if (_isPendingAcceptanceOverride) return true;
    final s = status.toUpperCase();
    return s == 'ASSIGNED' || s == 'RIDER_ASSIGNED' || s == 'OFFERED';
  }

  bool get hasTimedOffer => isPendingAcceptance;

  int get remainingOfferSeconds {
    if (_remainingOfferSecondsOverride >= 0) return _remainingOfferSecondsOverride;
    if (!isPendingAcceptance) return 0;

    if (riderOfferExpiresAt != null) {
      final now = DateTime.now().millisecondsSinceEpoch + _clockOffset;
      final remaining = riderOfferExpiresAt!.millisecondsSinceEpoch - now;
      return remaining > 0 ? (remaining / 1000).ceil() : 0;
    }

    if (createdAt.isNotEmpty) {
      try {
        final created = DateTime.parse(createdAt).toLocal();
        final elapsed = DateTime.now().difference(created).inSeconds;
        final rem = 60 - elapsed;
        return rem > 0 ? rem : 0;
      } catch (_) {}
    }

    return 60;
  }

  int calculateRemainingSeconds(DateTime? receivedAt) {
    if (!isPendingAcceptance) return 0;
    if (_remainingOfferSecondsOverride >= 0) return _remainingOfferSecondsOverride;
    if (riderOfferExpiresAt != null) {
      final now = DateTime.now().millisecondsSinceEpoch + _clockOffset;
      final remaining = riderOfferExpiresAt!.millisecondsSinceEpoch - now;
      return remaining > 0 ? (remaining / 1000).ceil() : 0;
    }
    if (receivedAt == null) return 60;
    final elapsed = DateTime.now().difference(receivedAt).inSeconds;
    final rem = 60 - elapsed;
    return rem > 0 ? rem : 0;
  }

  static double? _parseCoord(dynamic value) {
    if (value == null) return null;
    final parsed = double.tryParse(value.toString());
    return (parsed != null && parsed != 0.0) ? parsed : null;
  }

  factory OrderModel.fromJson(Map<String, dynamic> json) {
    var rawItems = json['items'] ?? json['orderItems'] ?? json['foodItems'] ?? json['orderDetails'] ?? [];
    List<OrderItemModel> itemsList = [];
    if (rawItems is List) {
      itemsList = rawItems.whereType<Map<String, dynamic>>().map((item) => OrderItemModel.fromJson(item)).toList();
    }

    String parsedId = json['id']?.toString() ??
        json['uuid']?.toString() ??
        json['orderId']?.toString() ??
        '';

    String ordNum = json['orderNumber']?.toString() ??
        json['orderNo']?.toString() ??
        (parsedId.length > 8 ? '#${parsedId.substring(0, 8)}' : '#$parsedId');

    // Customer parsing
    String custName = json['customerName']?.toString() ??
        json['userName']?.toString() ??
        json['customer']?['name']?.toString() ??
        json['user']?['name']?.toString() ??
        json['customer']?['fullName']?.toString() ??
        'Customer';

    String custPhone = json['customerPhone']?.toString() ??
        json['userPhone']?.toString() ??
        json['customer']?['phone']?.toString() ??
        json['user']?['phone']?.toString() ??
        json['customer']?['mobile']?.toString() ??
        '';

    String custAddress = json['customerAddress']?.toString() ??
        json['deliveryAddress']?.toString() ??
        json['address']?.toString() ??
        json['customer']?['address']?.toString() ??
        '';

    double? custLat = _parseCoord(json['customerLatitude']) ??
        _parseCoord(json['customerLat']) ??
        _parseCoord(json['deliveryLatitude']) ??
        _parseCoord(json['deliveryLat']) ??
        _parseCoord(json['latitude']) ??
        _parseCoord(json['customer']?['latitude']) ??
        _parseCoord(json['customer']?['lat']) ??
        _parseCoord(json['user']?['latitude']) ??
        _parseCoord(json['user']?['lat']);

    double? custLng = _parseCoord(json['customerLongitude']) ??
        _parseCoord(json['customerLng']) ??
        _parseCoord(json['deliveryLongitude']) ??
        _parseCoord(json['deliveryLng']) ??
        _parseCoord(json['longitude']) ??
        _parseCoord(json['customer']?['longitude']) ??
        _parseCoord(json['customer']?['lng']) ??
        _parseCoord(json['user']?['longitude']) ??
        _parseCoord(json['user']?['lng']);

    // Restaurant parsing
    String restName = json['restaurantName']?.toString() ??
        json['shopName']?.toString() ??
        json['restaurant']?['name']?.toString() ??
        json['shop']?['name']?.toString() ??
        'Restaurant';

    String restPhone = json['restaurantPhone']?.toString() ??
        json['shopPhone']?.toString() ??
        json['restaurant']?['phone']?.toString() ??
        json['shop']?['phone']?.toString() ??
        json['restaurant']?['mobile']?.toString() ??
        '';

    String restAddress = json['restaurantAddress']?.toString() ??
        json['shopAddress']?.toString() ??
        json['restaurant']?['address']?.toString() ??
        json['shop']?['address']?.toString() ??
        '';

    String rawRestImg = json['restaurantImage']?.toString() ??
        json['shopImage']?.toString() ??
        json['restaurant']?['imageUrl']?.toString() ??
        json['restaurant']?['image']?.toString() ??
        json['shop']?['image']?.toString() ??
        '';

    String restUpi = json['restaurantUpiId']?.toString() ??
        json['upiId']?.toString() ??
        json['restaurant']?['upiId']?.toString() ??
        json['shop']?['upiId']?.toString() ??
        '';

    double? restLat = _parseCoord(json['restaurantLatitude']) ??
        _parseCoord(json['restaurantLat']) ??
        _parseCoord(json['shopLatitude']) ??
        _parseCoord(json['shopLat']) ??
        _parseCoord(json['restaurant']?['latitude']) ??
        _parseCoord(json['restaurant']?['lat']) ??
        _parseCoord(json['shop']?['latitude']) ??
        _parseCoord(json['shop']?['lat']);

    double? restLng = _parseCoord(json['restaurantLongitude']) ??
        _parseCoord(json['restaurantLng']) ??
        _parseCoord(json['shopLongitude']) ??
        _parseCoord(json['shopLng']) ??
        _parseCoord(json['restaurant']?['longitude']) ??
        _parseCoord(json['restaurant']?['lng']) ??
        _parseCoord(json['shop']?['longitude']) ??
        _parseCoord(json['shop']?['lng']);

    double amount = 0.0;
    if (json['totalAmount'] != null) {
      amount = double.tryParse(json['totalAmount'].toString()) ?? 0.0;
    } else if (json['amount'] != null) {
      amount = double.tryParse(json['amount'].toString()) ?? 0.0;
    } else if (json['totalPrice'] != null) {
      amount = double.tryParse(json['totalPrice'].toString()) ?? 0.0;
    }

    double? parsedRiderPay;
    if (json['riderPayout'] != null) {
      parsedRiderPay = double.tryParse(json['riderPayout'].toString());
    } else if (json['riderPay'] != null) {
      parsedRiderPay = double.tryParse(json['riderPay'].toString());
    } else if (json['deliveryFee'] != null) {
      parsedRiderPay = double.tryParse(json['deliveryFee'].toString());
    } else if (json['riderEarnings'] != null) {
      parsedRiderPay = double.tryParse(json['riderEarnings'].toString());
    }

    final serverTime = (json['serverTimeEpochMs'] as num?)?.toInt();

    return OrderModel(
      id: parsedId,
      orderNumber: ordNum,
      customerName: custName,
      customerPhone: custPhone,
      customerAddress: custAddress,
      customerLatitude: custLat,
      customerLongitude: custLng,
      restaurantName: restName,
      restaurantPhone: restPhone,
      restaurantAddress: restAddress,
      restaurantImage: ApiService.resolveImageUrl(rawRestImg, width: 300),
      restaurantUpiId: restUpi,
      restaurantLatitude: restLat,
      restaurantLongitude: restLng,
      status: json['status']?.toString() ?? json['orderStatus']?.toString() ?? 'PENDING',
      totalAmount: amount,
      riderPay: parsedRiderPay,
      riderOfferExpiresAt: DateTime.tryParse(json['riderOfferExpiresAt']?.toString() ?? json['offerExpiresAt']?.toString() ?? ''),
      clockOffset: serverTime == null ? 0 : serverTime - DateTime.now().millisecondsSinceEpoch,
      pickupDistanceKm: (json['pickupDistanceKm'] as num?)?.toDouble(),
      dropDistanceKm: (json['dropDistanceKm'] as num?)?.toDouble(),
      pickupEtaMinutes: (json['pickupEtaMinutes'] as num?)?.toInt(),
      paymentMethod: json['paymentMethod']?.toString() ?? json['paymentMode']?.toString() ?? 'CASH',
      paymentStatus: json['paymentStatus']?.toString() ?? 'PENDING',
      createdAt: json['createdAt']?.toString() ?? json['orderTime']?.toString() ?? '',
      items: itemsList,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'orderNumber': orderNumber,
      'customerName': customerName,
      'customerPhone': customerPhone,
      'customerAddress': customerAddress,
      'customerLatitude': customerLatitude,
      'customerLongitude': customerLongitude,
      'restaurantName': restaurantName,
      'restaurantPhone': restaurantPhone,
      'restaurantAddress': restaurantAddress,
      if (restaurantImage.isNotEmpty) 'restaurantImage': restaurantImage,
      if (restaurantUpiId.isNotEmpty) 'restaurantUpiId': restaurantUpiId,
      'restaurantLatitude': restaurantLatitude,
      'restaurantLongitude': restaurantLongitude,
      'status': status,
      'totalAmount': totalAmount,
      if (riderPay != null) 'riderPay': riderPay,
      'paymentMethod': paymentMethod,
      'paymentStatus': paymentStatus,
      'createdAt': createdAt,
      'items': items.map((e) => e.toJson()).toList(),
    };
  }
}
