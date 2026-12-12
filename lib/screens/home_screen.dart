import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/notification_service.dart';
import 'login_screen.dart';
import 'order_detail_screen.dart';

class HomeScreen extends StatefulWidget {
  final String phone;

  const HomeScreen({super.key, required this.phone});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late TabController _tabController;
  bool _isAvailable = true;
  bool _isTogglingAvailability = false;
  List<OrderModel> _orders = [];
  bool _isLoadingOrders = true;
  String? _partnerName;
  double? _riderRating;
  int _riderRatingCount = 0;
  DateTime? _lastFetchTime;

  // 60-second Offer Countdown & Siren State
  Timer? _offerCountdownTimer;
  final Map<String, DateTime> _offerReceivedTimeMap = {};
  final Set<String> _processingOfferIds = {};
  final Set<String> _autoDeclinedIds = {};
  String? _activeBottomSheetOrderId;

  // Notification State
  int _unreadNotificationCount = 0;
  int? _unsettledCollectionPaise;
  bool _settlementRequired = false;
  List<Map<String, dynamic>> _notifications = [];
  StreamSubscription? _sseSubscription;
  StreamSubscription<RemoteMessage>? _fcmSubscription;

  // GPS & Background Tracking State
  Position? _currentPosition;
  bool _isGpsActive = false;
  Timer? _locationTimer;
  StreamSubscription<Position>? _positionStreamSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabController = TabController(length: 2, vsync: this);
    _loadPartnerInfo();
    _fetchOrders(force: true);
    _initGpsTracking();
    _initNotifications();
    _startOfferCountdownTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadPartnerInfo();
      _fetchOrders(force: true);
      _fetchUnreadCount();
      _initGpsTracking();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabController.dispose();
    _locationTimer?.cancel();
    _positionStreamSubscription?.cancel();
    _offerCountdownTimer?.cancel();
    _sseSubscription?.cancel();
    _fcmSubscription?.cancel();
    super.dispose();
  }

  int _getRemainingOfferSeconds(OrderModel order) {
    if (!order.isPendingAcceptance) return 0;
    var receivedAt = _offerReceivedTimeMap[order.id];
    if (receivedAt == null) {
      receivedAt = DateTime.now();
      _offerReceivedTimeMap[order.id] = receivedAt;
    }
    final elapsed = DateTime.now().difference(receivedAt).inSeconds;
    final remaining = 60 - elapsed;
    return remaining > 0 ? remaining : 0;
  }

  void _startOfferCountdownTicker() {
    _offerCountdownTimer?.cancel();
    _offerCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final pending = _pendingAcceptanceOrders;
      if (pending.isEmpty) return;

      setState(() {});
      _checkAndShowNewOrderBottomSheet();

      for (final order in pending) {
        final rem = _getRemainingOfferSeconds(order);
        if (rem <= 0 && !_autoDeclinedIds.contains(order.id) && !_processingOfferIds.contains(order.id)) {
          if (_activeBottomSheetOrderId == order.id && Navigator.canPop(context)) {
            Navigator.pop(context);
          }
          _handleDeclineOffer(order, isTimeout: true);
        }
      }
    });
  }

  List<OrderModel> get _pendingAcceptanceOrders {
    return _orders
        .where((o) => o.isPendingAcceptance && !_autoDeclinedIds.contains(o.id))
        .toList();
  }

  void _checkAndShowNewOrderBottomSheet() {
    if (!mounted || !_isAvailable) return;
    final pending = _pendingAcceptanceOrders;
    if (pending.isEmpty) return;

    final order = pending.first;
    if (_activeBottomSheetOrderId == order.id) return;

    _activeBottomSheetOrderId = order.id;

    showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _buildNewOrderOfferBottomSheet(ctx, order),
    ).then((_) {
      if (_activeBottomSheetOrderId == order.id) {
        _activeBottomSheetOrderId = null;
      }
    });
  }

  Widget _buildNewOrderOfferBottomSheet(BuildContext ctx, OrderModel order) {
    return StatefulBuilder(
      builder: (context, setSheetState) {
        final remSeconds = _getRemainingOfferSeconds(order);
        final isProcessing = _processingOfferIds.contains(order.id);

        double pickupKm = 1.6;
        double dropKm = 0.74;

        if (_currentPosition != null && order.restaurantLatitude != null && order.restaurantLongitude != null) {
          final distM = Geolocator.distanceBetween(
            _currentPosition!.latitude,
            _currentPosition!.longitude,
            order.restaurantLatitude!,
            order.restaurantLongitude!,
          );
          pickupKm = (distM / 1000.0);
        }

        if (order.restaurantLatitude != null && order.restaurantLongitude != null &&
            order.customerLatitude != null && order.customerLongitude != null) {
          final distM = Geolocator.distanceBetween(
            order.restaurantLatitude!,
            order.restaurantLongitude!,
            order.customerLatitude!,
            order.customerLongitude!,
          );
          dropKm = (distM / 1000.0);
        }

        final int etaMins = (pickupKm / 0.4).ceil().clamp(2, 25);
        final double estimatedEarnings = (order.totalAmount * 0.15 + 30).clamp(35.0, 250.0);

        return Container(
          margin: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(28),
            boxShadow: const [
              BoxShadow(
                color: Colors.black26,
                blurRadius: 16,
                spreadRadius: 4,
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top "New order" Pill Badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.grey[100],
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.green[400]!, width: 1.5),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'New order',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey[800],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.red[100],
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${remSeconds}s',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.red[800],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Estimated earnings section
                Text(
                  'Estimated earnings',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: Colors.grey[600],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '₹${estimatedEarnings.toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontSize: 42,
                    fontWeight: FontWeight.bold,
                    color: Colors.black87,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Pickup: ${pickupKm.toStringAsFixed(1)} kms  |  Drop: ${dropKm.toStringAsFixed(2)} kms',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: Colors.grey[600],
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(height: 1, color: Colors.black12),
                const SizedBox(height: 16),

                // PICK UP Badge & Restaurant Details
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.grey[700],
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'PICK UP',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    order.restaurantName,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                if (order.restaurantAddress.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      order.restaurantAddress,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.grey[600],
                      ),
                    ),
                  ),
                const SizedBox(height: 8),

                Row(
                  children: [
                    Icon(Icons.access_time_rounded, size: 16, color: Colors.grey[600]),
                    const SizedBox(width: 4),
                    Text(
                      'You are $etaMins mins away',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: Colors.grey[600],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                // Accept order Button (Green capsule with dark circle & arrow icon)
                GestureDetector(
                  onTap: isProcessing
                      ? null
                      : () async {
                          Navigator.pop(ctx);
                          _handleAcceptOffer(order);
                        },
                  child: Container(
                    height: 60,
                    decoration: BoxDecoration(
                      color: const Color(0xFF38B000),
                      borderRadius: BorderRadius.circular(30),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(width: 6),
                        Container(
                          width: 48,
                          height: 48,
                          decoration: const BoxDecoration(
                            color: Color(0xFF2B4C3F),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.arrow_forward_rounded,
                            color: Colors.white,
                            size: 26,
                          ),
                        ),
                        Expanded(
                          child: Center(
                            child: isProcessing
                                ? const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                                  )
                                : const Text(
                                    'Accept order',
                                    style: TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 54),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 10),
                // Decline Button
                TextButton(
                  onPressed: isProcessing
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          _handleDeclineOffer(order);
                        },
                  child: Text(
                    'Decline offer',
                    style: TextStyle(color: Colors.grey[600], fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _loadPartnerInfo() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _partnerName = prefs.getString('partner_name') ?? 'Rider';
      });
    }
    final profile = await ApiService.getProfile(widget.phone);
    if (!mounted || profile == null) return;
    final fetchedName = profile['name']?.toString().trim();
    if (fetchedName != null && fetchedName.isNotEmpty) {
      await prefs.setString('partner_name', fetchedName);
    }
    if (!mounted) return;
    setState(() {
      if (fetchedName != null && fetchedName.isNotEmpty) {
        _partnerName = fetchedName;
      }
      _unsettledCollectionPaise = (profile['unsettledCollectionPaise'] as num?)?.toInt();
      _settlementRequired = profile['settlementRequired'] == true;
      _isAvailable = profile['available'] == true;
      _riderRating = (profile['rating'] as num?)?.toDouble();
      _riderRatingCount = (profile['ratingCount'] as num?)?.toInt() ?? 0;
    });
  }

  Future<void> _initNotifications() async {
    _fetchUnreadCount();
    _connectSse();

    _fcmSubscription = NotificationService.onMessageStream?.listen((message) {
      if (mounted) {
        _fetchUnreadCount();
        _fetchOrders(force: true);
        _loadPartnerInfo();
      }
    });

    NotificationService.registerTokenForLoggedInUser();
  }

  Future<void> _fetchUnreadCount() async {
    final count = await ApiService.getUnreadNotificationCount(widget.phone);
    if (mounted) {
      setState(() => _unreadNotificationCount = count);
    }
  }

  void _connectSse() {
    _sseSubscription?.cancel();
    _sseSubscription = ApiService.connectNotificationSse(widget.phone).listen((data) {
      final eventType = data['eventType']?.toString().toUpperCase() ?? '';
      if (eventType == 'PING' || eventType == 'HEARTBEAT' || eventType == 'KEEP_ALIVE' || eventType == 'INIT') {
        return;
      }
      if (mounted) {
        _fetchUnreadCount();
        _fetchOrders(force: false);
        _loadPartnerInfo();
      }
    });
  }

  Future<void> _initGpsTracking() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return;

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) return;
      }

      if (permission == LocationPermission.deniedForever) return;

      if (permission == LocationPermission.whileInUse) {
        try {
          await Geolocator.requestPermission();
        } catch (_) {}
      }

      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      if (mounted) {
        setState(() {
          _currentPosition = position;
          _isGpsActive = true;
        });
      }

      _syncLocation(position.latitude, position.longitude);

      _locationTimer?.cancel();
      _positionStreamSubscription?.cancel();

      late LocationSettings locationSettings;
      if (defaultTargetPlatform == TargetPlatform.android) {
        locationSettings = AndroidSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 30,
          forceLocationManager: true,
          intervalDuration: const Duration(seconds: 45),
          foregroundNotificationConfig: const ForegroundNotificationConfig(
            notificationTitle: "Parindey Delivery Online 🛵",
            notificationText: "Live location sync active for delivery assignments",
            notificationIcon: AndroidResource(name: 'ic_launcher'),
            enableWakeLock: true,
          ),
        );
      } else {
        locationSettings = const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 30,
        );
      }

      _positionStreamSubscription = Geolocator.getPositionStream(
        locationSettings: locationSettings,
      ).listen((Position pos) {
        if (_isAvailable && mounted) {
          setState(() {
            _currentPosition = pos;
            _isGpsActive = true;
          });
          _syncLocation(pos.latitude, pos.longitude);
        }
      });

      _locationTimer = Timer.periodic(const Duration(seconds: 45), (timer) async {
        if (_isAvailable && mounted) {
          try {
            Position pos = await Geolocator.getCurrentPosition(
              desiredAccuracy: LocationAccuracy.high,
            );
            if (mounted) {
              setState(() => _currentPosition = pos);
              _syncLocation(pos.latitude, pos.longitude);
            }
          } catch (_) {}
        }
      });
    } catch (_) {}
  }

  Future<void> _syncLocation(double lat, double lng) async {
    await ApiService.updateLocation(widget.phone, lat, lng);
  }

  Future<void> _fetchOrders({bool force = false}) async {
    final now = DateTime.now();
    if (!force && _lastFetchTime != null && now.difference(_lastFetchTime!).inSeconds < 8) {
      return;
    }
    _lastFetchTime = now;

    if (_orders.isEmpty) {
      setState(() => _isLoadingOrders = true);
    }

    final orders = await ApiService.getAssignedOrders(widget.phone);
    if (!mounted) return;

    final fetchedIds = orders.map((o) => o.id).toSet();
    _autoDeclinedIds.removeWhere((id) => !fetchedIds.contains(id));
    _offerReceivedTimeMap.removeWhere((id, _) => !fetchedIds.contains(id));

    for (final o in orders) {
      if (o.isPendingAcceptance && !_offerReceivedTimeMap.containsKey(o.id)) {
        _offerReceivedTimeMap[o.id] = DateTime.now();
      }
    }

    setState(() {
      _orders = orders;
      _isLoadingOrders = false;
    });

    _checkAndShowNewOrderBottomSheet();

    final syncCandidates = orders
        .where((o) => !_autoDeclinedIds.contains(o.id) && !_processingOfferIds.contains(o.id))
        .toList();
    await NotificationService.syncPendingOffers(syncCandidates);

    for (final o in syncCandidates) {
      final rem = _getRemainingOfferSeconds(o);
      if (o.isPendingAcceptance && rem <= 0) {
        _handleDeclineOffer(o, isTimeout: true);
      }
    }
  }

  Future<void> _handleAcceptOffer(OrderModel order) async {
    if (_processingOfferIds.contains(order.id)) return;
    setState(() => _processingOfferIds.add(order.id));
    await NotificationService.resolveOffer(order.id);

    final res = await ApiService.acceptOrder(order.id, widget.phone);
    if (!mounted) return;

    _offerReceivedTimeMap.remove(order.id);
    setState(() => _processingOfferIds.remove(order.id));

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res['message']?.toString() ?? 'Order status updated'),
        backgroundColor: res['success'] == true ? Colors.green[700] : Colors.red[700],
        duration: const Duration(seconds: 3),
      ),
    );
    await _fetchOrders(force: true);
  }

  Future<void> _handleDeclineOffer(OrderModel order, {bool isTimeout = false}) async {
    if (_processingOfferIds.contains(order.id)) return;
    setState(() {
      _processingOfferIds.add(order.id);
      if (isTimeout) _autoDeclinedIds.add(order.id);
    });
    await NotificationService.resolveOffer(order.id);

    final res = await ApiService.declineOrder(
      order.id,
      widget.phone,
      reason: isTimeout ? 'TIMEOUT_60S' : 'DECLINED',
    );
    if (!mounted) return;

    _offerReceivedTimeMap.remove(order.id);
    setState(() => _processingOfferIds.remove(order.id));

    if (res['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isTimeout
                ? 'Order ${order.orderNumber} offer expired (60s timeout) — returned to pool.'
                : 'Order ${order.orderNumber} declined.',
          ),
          backgroundColor: isTimeout ? Colors.orange[800] : Colors.grey[800],
          duration: const Duration(seconds: 4),
        ),
      );
    } else if (!isTimeout) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Could not decline order'),
          backgroundColor: Colors.red[700],
        ),
      );
    }
    await _fetchOrders(force: true);
  }

  void _toggleAvailability(bool value) async {
    setState(() => _isTogglingAvailability = true);
    await ApiService.updateAvailability(widget.phone, value);
    if (mounted) {
      setState(() {
        _isTogglingAvailability = false;
        _isAvailable = value;
      });

      if (_isAvailable) {
        _initGpsTracking();
      } else {
        _positionStreamSubscription?.cancel();
        _locationTimer?.cancel();
        setState(() => _isGpsActive = false);
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isAvailable ? 'You are now ONLINE — Live Location Active' : 'You are now OFFLINE — Location Sync Stopped'),
          backgroundColor: _isAvailable ? Colors.green : Colors.grey[700],
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _showNotificationsSheet() async {
    final notifs = await ApiService.getNotifications(widget.phone);
    if (!mounted) return;

    setState(() {
      _notifications = notifs;
    });

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) => Container(
          height: MediaQuery.of(context).size.height * 0.7,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'In-App Notifications',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  if (_notifications.isNotEmpty)
                    TextButton(
                      onPressed: () async {
                        await ApiService.markAllNotificationsRead(widget.phone);
                        final fresh = await ApiService.getNotifications(widget.phone);
                        if (mounted) {
                          setState(() => _unreadNotificationCount = 0);
                          setSheetState(() => _notifications = fresh);
                        }
                      },
                      child: const Text('Mark All Read'),
                    ),
                ],
              ),
              const Divider(),
              Expanded(
                child: _notifications.isEmpty
                    ? const Center(child: Text('No notifications right now.'))
                    : ListView.builder(
                        itemCount: _notifications.length,
                        itemBuilder: (context, i) {
                          final item = _notifications[i];
                          final isRead = item['read'] == true || item['isRead'] == true;
                          return ListTile(
                            leading: Icon(
                              isRead ? Icons.notifications_none : Icons.notifications_active,
                              color: isRead ? Colors.grey : Colors.deepOrange,
                            ),
                            title: Text(
                              item['title']?.toString() ?? 'Notification',
                              style: TextStyle(
                                fontWeight: isRead ? FontWeight.normal : FontWeight.bold,
                              ),
                            ),
                            subtitle: Text(item['message']?.toString() ?? item['body']?.toString() ?? ''),
                            onTap: () async {
                              final id = item['id']?.toString();
                              if (id != null && id.isNotEmpty) {
                                await ApiService.markNotificationRead(id);
                                _fetchUnreadCount();
                              }
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showEarningsSheet() async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    final data = await ApiService.getRiderEarningsByPhone(widget.phone);

    if (!mounted) return;
    Navigator.pop(context);

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: Colors.green[50], shape: BoxShape.circle),
                  child: const Icon(Icons.account_balance_wallet, color: Colors.green),
                ),
                const SizedBox(width: 12),
                const Text(
                  'Rider Earnings Summary',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const Divider(height: 24),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Total Deliveries Completed'),
              trailing: Text(
                '${data?['totalDeliveries'] ?? data?['completedOrders'] ?? _deliveredOrders.length}',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Total Earnings'),
              trailing: Text(
                '₹${data?['totalEarnings'] ?? data?['amount'] ?? '0.00'}',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Colors.green),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Payout Status'),
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: Colors.blue[50], borderRadius: BorderRadius.circular(12)),
                child: Text(
                  '${data?['payoutStatus'] ?? "ACTIVE"}',
                  style: const TextStyle(color: Colors.blue, fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  void _logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await NotificationService.stopSiren();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const LoginScreen()),
      (route) => false,
    );
  }

  List<OrderModel> get _activeOrders {
    return _orders.where((o) {
      final s = o.status.toUpperCase();
      return s != 'DELIVERED' && s != 'CANCELLED' && s != 'COMPLETED' && s != 'REJECTED';
    }).toList();
  }

  List<OrderModel> get _deliveredOrders {
    return _orders.where((o) {
      final s = o.status.toUpperCase();
      return s == 'DELIVERED' || s == 'COMPLETED';
    }).toList();
  }

  Color _getStatusColor(String status) {
    switch (status.toUpperCase()) {
      case 'OUT_FOR_DELIVERY':
        return Colors.orange[800]!;
      case 'DELIVERED':
      case 'COMPLETED':
        return Colors.green[700]!;
      case 'ASSIGNED':
      case 'ACCEPTED':
        return Colors.blue[700]!;
      case 'CANCELLED':
      case 'REJECTED':
        return Colors.red[700]!;
      default:
        return Colors.deepPurple;
    }
  }

  @override
  Widget build(BuildContext context) {
    const primaryColor = Colors.deepOrange;

    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Parindey Delivery',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Row(
              children: [
                Text(
                  '${widget.phone} • ${_partnerName ?? "Rider"}',
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
                if (_riderRating != null) ...[
                  const SizedBox(width: 8),
                  const Icon(Icons.star_rounded, color: Colors.amber, size: 14),
                  Text(
                    '${_riderRating!.toStringAsFixed(1)} ($_riderRatingCount)',
                    style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ],
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.account_balance_wallet_outlined),
            tooltip: 'Rider Earnings',
            onPressed: _showEarningsSheet,
          ),
          Stack(
            alignment: Alignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.notifications_outlined),
                tooltip: 'In-App Notifications',
                onPressed: _showNotificationsSheet,
              ),
              if (_unreadNotificationCount > 0)
                Positioned(
                  top: 8,
                  right: 8,
                  child: CircleAvatar(
                    radius: 8,
                    backgroundColor: Colors.amber,
                    child: Text(
                      '$_unreadNotificationCount',
                      style: const TextStyle(fontSize: 10, color: Colors.black, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Orders',
            onPressed: () {
              _fetchOrders(force: true);
              _fetchUnreadCount();
              _initGpsTracking();
            },
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Logout',
            onPressed: () {
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Logout'),
                  content: const Text('Are you sure you want to log out?'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel'),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _logout();
                      },
                      child: const Text('Logout', style: TextStyle(color: Colors.white)),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          if (_settlementRequired)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: Colors.red[800],
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Cash Settlement Required! Pending: ₹${((_unsettledCollectionPaise ?? 0) / 100).toStringAsFixed(2)}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),

          // Online / Offline Status Toggle Card
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            color: Colors.white,
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _isAvailable ? Colors.green[50] : Colors.grey[200],
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    _isAvailable ? Icons.two_wheeler : Icons.do_not_disturb_on,
                    color: _isAvailable ? Colors.green : Colors.grey[600],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isAvailable ? 'Status: ONLINE' : 'Status: OFFLINE',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: _isAvailable ? Colors.green[800] : Colors.grey[800],
                        ),
                      ),
                      Text(
                        _isAvailable ? 'Ready for orders — Background location active 🛵' : 'Turn online to start receiving orders',
                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                      ),
                    ],
                  ),
                ),
                Switch.adaptive(
                  value: _isAvailable,
                  activeColor: Colors.green,
                  onChanged: _isTogglingAvailability ? null : _toggleAvailability,
                ),
              ],
            ),
          ),

          // GPS Location Sync Banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: _isGpsActive ? Colors.blue[50] : Colors.amber[50],
            child: Row(
              children: [
                Icon(
                  _isGpsActive ? Icons.gps_fixed : Icons.gps_not_fixed,
                  size: 18,
                  color: _isGpsActive ? Colors.blue[800] : Colors.amber[900],
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _isGpsActive && _currentPosition != null
                        ? 'Live GPS Active: ${_currentPosition!.latitude.toStringAsFixed(4)}, ${_currentPosition!.longitude.toStringAsFixed(4)}'
                        : 'GPS Location Sync Pending / Disabled',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _isGpsActive ? Colors.blue[900] : Colors.amber[900],
                    ),
                  ),
                ),
                if (!_isGpsActive)
                  TextButton(
                    onPressed: _initGpsTracking,
                    child: const Text('Enable GPS', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ),

          // 60-Second Offer Notification Banner for pending acceptance
          if (_pendingAcceptanceOrders.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(12),
              color: Colors.red[700],
              child: Column(
                children: _pendingAcceptanceOrders.map((order) {
                  final isProcessing = _processingOfferIds.contains(order.id);
                  final remSeconds = _getRemainingOfferSeconds(order);

                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4.0),
                    child: Row(
                      children: [
                        const Icon(Icons.alarm_on_rounded, color: Colors.white, size: 24),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'NEW ORDER #${order.orderNumber} • ${remSeconds}s LEFT',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(backgroundColor: Colors.black26),
                          onPressed: isProcessing ? null : () => _handleDeclineOffer(order),
                          child: const Text('DECLINE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                        ),
                        const SizedBox(width: 6),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.green[800]),
                          onPressed: isProcessing ? null : () => _handleAcceptOffer(order),
                          child: isProcessing
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : Text('ACCEPT (${remSeconds}s)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),

          // Tabs
          TabBar(
            controller: _tabController,
            labelColor: primaryColor,
            unselectedLabelColor: Colors.grey[600],
            indicatorColor: primaryColor,
            indicatorWeight: 3,
            tabs: [
              Tab(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text('Active Orders'),
                    if (_activeOrders.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      CircleAvatar(
                        radius: 10,
                        backgroundColor: primaryColor,
                        child: Text(
                          '${_activeOrders.length}',
                          style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Tab(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text('Delivered'),
                    if (_deliveredOrders.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      CircleAvatar(
                        radius: 10,
                        backgroundColor: Colors.green,
                        child: Text(
                          '${_deliveredOrders.length}',
                          style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),

          // TabBarView
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildOrderList(_activeOrders, emptyMessage: 'No active orders assigned right now.'),
                _buildOrderList(_deliveredOrders, emptyMessage: 'No completed/delivered orders yet.'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderList(List<OrderModel> list, {required String emptyMessage}) {
    if (_isLoadingOrders && _orders.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (list.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _fetchOrders(force: true),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Container(
            height: 350,
            alignment: Alignment.center,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.inbox_outlined, size: 64, color: Colors.grey[400]),
                const SizedBox(height: 12),
                Text(
                  emptyMessage,
                  style: TextStyle(color: Colors.grey[600], fontSize: 16),
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: () => _fetchOrders(force: true),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _fetchOrders(force: true),
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: list.length,
        itemBuilder: (context, index) {
          final order = list[index];
          final statusColor = _getStatusColor(order.status);
          final isPending = order.isPendingAcceptance;
          final remSeconds = _getRemainingOfferSeconds(order);

          return Card(
            elevation: 2,
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: isPending ? BorderSide(color: Colors.red[400]!, width: 2) : BorderSide.none,
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => OrderDetailScreen(
                      orderId: order.id,
                      phone: widget.phone,
                      initialOrder: order,
                    ),
                  ),
                );
                _fetchOrders(force: true);
              },
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Order ${order.orderNumber}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: statusColor.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: statusColor.withOpacity(0.5)),
                          ),
                          child: Text(
                            isPending ? 'OFFER (${remSeconds}s)' : order.status.replaceAll('_', ' '),
                            style: TextStyle(
                              color: statusColor,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 20),

                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (order.restaurantImage.isNotEmpty) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.network(
                              order.restaurantImage,
                              width: 44,
                              height: 44,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 44,
                                height: 44,
                                color: Colors.deepOrange[50],
                                child: const Icon(Icons.storefront, color: Colors.deepOrange),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ] else ...[
                          const Icon(Icons.storefront, color: Colors.deepOrange, size: 22),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                order.restaurantName,
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                              ),
                              if (order.restaurantAddress.isNotEmpty)
                                Text(
                                  order.restaurantAddress,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Colors.grey[600], fontSize: 12),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.location_on, color: Colors.blue, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                order.customerName,
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                              ),
                              if (order.customerAddress.isNotEmpty)
                                Text(
                                  order.customerAddress,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Colors.grey[600], fontSize: 12),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const Divider(height: 20),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '₹${order.totalAmount.toStringAsFixed(2)} • ${order.paymentMethod}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.black87),
                        ),
                        const Row(
                          children: [
                            Text(
                              'View Details',
                              style: TextStyle(color: Colors.deepOrange, fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            Icon(Icons.chevron_right, color: Colors.deepOrange, size: 18),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
