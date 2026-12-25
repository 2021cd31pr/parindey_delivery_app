import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/notification_service.dart';
import 'login_screen.dart';
import 'order_detail_screen.dart';
import 'profile_screen.dart';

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
  String _cityName = 'Indore';
  DateTime? _lastFetchTime;
  DateTime? _lastGpsSyncTime;

  // 30-second DB-Synced Offer Countdown State
  Timer? _offerCountdownTimer;
  Timer? _fallbackRefreshTimer;
  final Map<String, DateTime> _offerReceivedTimeMap = {};
  final Set<String> _processingOfferIds = {};
  final Set<String> _autoDeclinedIds = {};
  String? _activeBottomSheetOrderId;

  // Notification State
  int _unreadNotificationCount = 0;
  int? _unsettledCollectionPaise;
  int? _settlementLimitPaise;
  bool _settlementRequired = false;
  List<Map<String, dynamic>> _notifications = [];
  StreamSubscription? _sseSubscription;
  StreamSubscription<RemoteMessage>? _fcmSubscription;

  // GPS & Background Tracking State
  Position? _currentPosition;
  bool _isGpsActive = false;
  StreamSubscription<Position>? _positionStreamSubscription;

  String _verificationStatus = 'VERIFIED';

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
    _startFallbackRefreshTimer();
  }

  void _startFallbackRefreshTimer() {
    _fallbackRefreshTimer?.cancel();
    _fallbackRefreshTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (mounted && _isAvailable) {
        _fetchOrders(force: false);
        _loadPartnerInfo();
        _fetchUnreadCount();
        _fetchWallet();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadPartnerInfo();
      _fetchOrders(force: true);
      _fetchUnreadCount();
      if (_positionStreamSubscription == null) {
        _initGpsTracking();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabController.dispose();
    _positionStreamSubscription?.cancel();
    _offerCountdownTimer?.cancel();
    _fallbackRefreshTimer?.cancel();
    _sseSubscription?.cancel();
    _fcmSubscription?.cancel();
    ApiService.stopSse();
    super.dispose();
  }

  Future<void> _makeCall(String phoneNumber) async {
    final Uri launchUri = Uri(
      scheme: 'tel',
      path: phoneNumber,
    );
    try {
      if (await canLaunchUrl(launchUri)) {
        await launchUrl(launchUri);
      } else {
        await launchUrl(launchUri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not launch phone call to $phoneNumber')),
        );
      }
    }
  }

  int _getRemainingOfferSeconds(OrderModel order) {
    if (!order.isPendingAcceptance) return 0;
    var receivedAt = _offerReceivedTimeMap[order.id];
    if (receivedAt == null) {
      if (order.createdAt.isNotEmpty) {
        try {
          receivedAt = DateTime.parse(order.createdAt).toLocal();
        } catch (_) {
          receivedAt = DateTime.now();
        }
      } else {
        receivedAt = DateTime.now();
      }
      _offerReceivedTimeMap[order.id] = receivedAt;
    }
    return order.calculateRemainingSeconds(receivedAt);
  }

  void _startOfferCountdownTicker() {
    _offerCountdownTimer?.cancel();
    _offerCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final pending = _pendingAcceptanceOrders;
      if (pending.isEmpty) return;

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
    if (!mounted || !_isAvailable || _settlementRequired || _activeBottomSheetOrderId != null) return;
    final pending = _pendingAcceptanceOrders;
    if (pending.isEmpty) return;

    final order = pending.first;
    final remSec = _getRemainingOfferSeconds(order);
    if (remSec <= 0) return;

    _activeBottomSheetOrderId = order.id;

    NotificationService.startSiren(
      orderId: order.id,
      title: 'New Delivery Task Assigned! 🛵',
      body: 'Tap to view order details and accept or decline.',
      offerExpiresAtEpochMs: DateTime.now().millisecondsSinceEpoch + (remSec * 1000),
    );

    showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => RiderOfferSheet(
        order: order,
        getRemainingSeconds: _getRemainingOfferSeconds,
        onAccept: (ord) => _handleAcceptOffer(ord),
        onDecline: (ord) => _handleDeclineOffer(ord),
      ),
    ).whenComplete(() {
      _activeBottomSheetOrderId = null;
      NotificationService.resolveOffer(order.id);
    });
  }

  Future<void> _loadPartnerInfo() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      _partnerName = prefs.getString('partner_name') ?? 'Rider';
    }
    final profile = await ApiService.getProfile(widget.phone);
    if (!mounted || profile == null) return;
    final fetchedName = profile['name']?.toString().trim();
    final fetchedCity = profile['cityName']?.toString() ?? profile['city']?.toString();
    if (fetchedName != null && fetchedName.isNotEmpty) {
      await prefs.setString('partner_name', fetchedName);
    }
    
    _fetchWallet();

    if (!mounted) return;
    setState(() {
      if (fetchedName != null && fetchedName.isNotEmpty) {
        _partnerName = fetchedName;
      }
      if (fetchedCity != null && fetchedCity.isNotEmpty) {
        _cityName = fetchedCity;
      }
      _unsettledCollectionPaise = (profile['unsettledCollectionPaise'] as num?)?.toInt();
      _settlementRequired = profile['settlementRequired'] == true;
      _isAvailable = profile['available'] == true;
      _riderRating = (profile['rating'] as num?)?.toDouble() ?? 5.0;
      _riderRatingCount = (profile['ratingCount'] as num?)?.toInt() ?? 1;
      _verificationStatus = profile['verificationStatus']?.toString().toUpperCase() ?? 'VERIFIED';
      
      if (_verificationStatus != 'VERIFIED') {
        _isAvailable = false;
        _orders = [];
      }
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
      if (eventType == 'PING' || eventType == 'HEARTBEAT' || eventType == 'KEEP_ALIVE') {
        return;
      }
      if (eventType == 'INIT' || eventType == 'NOTIFICATION' || eventType == 'RIDER_DATA_CHANGED' || eventType == 'FLOATING_WALLET_FULL') {
        if (mounted) {
          _fetchUnreadCount();
          _fetchOrders(force: true);
          _loadPartnerInfo();
        }
      } else if (mounted) {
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
        desiredAccuracy: LocationAccuracy.medium,
      );

      _currentPosition = position;
      _isGpsActive = true;

      _syncLocation(position.latitude, position.longitude);

      await _positionStreamSubscription?.cancel();

      late LocationSettings locationSettings;
      if (defaultTargetPlatform == TargetPlatform.android) {
        locationSettings = AndroidSettings(
          accuracy: LocationAccuracy.medium,
          distanceFilter: 50,
          intervalDuration: const Duration(seconds: 30),
        );
      } else {
        locationSettings = const LocationSettings(
          accuracy: LocationAccuracy.medium,
          distanceFilter: 50,
        );
      }

      _positionStreamSubscription = Geolocator.getPositionStream(
        locationSettings: locationSettings,
      ).listen(
        (Position pos) {
          if (_isAvailable && mounted) {
            _currentPosition = pos;
            _isGpsActive = true;
            _syncLocation(pos.latitude, pos.longitude);
          }
        },
        onError: (e) {
          debugPrint('Geolocator stream error: $e');
        },
        cancelOnError: false,
      );
    } catch (_) {}
  }

  Future<void> _syncLocation(double lat, double lng) async {
    final now = DateTime.now();
    if (_lastGpsSyncTime != null && now.difference(_lastGpsSyncTime!).inSeconds < 25) {
      return;
    }
    _lastGpsSyncTime = now;
    await ApiService.updateLocation(widget.phone, lat, lng);
  }

  Future<void> _fetchOrders({bool force = false}) async {
    final now = DateTime.now();
    if (!force && _lastFetchTime != null && now.difference(_lastFetchTime!).inSeconds < 8) {
      return;
    }
    _lastFetchTime = now;

    if (_orders.isEmpty && mounted) {
      setState(() => _isLoadingOrders = true);
    }

    final fetchedOrders = await ApiService.getAssignedOrders(widget.phone);
    if (!mounted) return;

    if (fetchedOrders != null) {
      final orders = fetchedOrders;

      final fetchedIds = orders.map((o) => o.id).toSet();
      _autoDeclinedIds.removeWhere((id) => !fetchedIds.contains(id));
      _offerReceivedTimeMap.removeWhere((id, _) => !fetchedIds.contains(id));

      for (final o in orders) {
        if (o.isPendingAcceptance && !_offerReceivedTimeMap.containsKey(o.id)) {
          if (o.createdAt.isNotEmpty) {
            try {
              _offerReceivedTimeMap[o.id] = DateTime.parse(o.createdAt).toLocal();
            } catch (_) {
              _offerReceivedTimeMap[o.id] = DateTime.now();
            }
          } else {
            _offerReceivedTimeMap[o.id] = DateTime.now();
          }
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
    } else if (_orders.isNotEmpty) {
      setState(() => _isLoadingOrders = false);
    }
  }

  Future<bool> _handleAcceptOffer(OrderModel order) async {
    if (_processingOfferIds.contains(order.id)) return false;
    setState(() => _processingOfferIds.add(order.id));
    await NotificationService.resolveOffer(order.id);

    final res = await ApiService.acceptOrder(order.id, widget.phone);
    if (!mounted) return false;

    _offerReceivedTimeMap.remove(order.id);
    setState(() => _processingOfferIds.remove(order.id));

    final success = res['success'] == true;
    if (!success && res['statusCode'] == 409 && (res['message']?.toString().toLowerCase().contains('wallet') ?? false)) {
      _fetchWallet();
    }
    
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res['message']?.toString() ?? (success ? 'Order accepted successfully' : 'Failed to accept order')),
        backgroundColor: success ? const Color(0xFF1A365D) : const Color(0xFFD42B2B),
        duration: const Duration(seconds: 3),
      ),
    );
    await _fetchOrders(force: true);
    return success;
  }

  Future<bool> _handleDeclineOffer(OrderModel order, {bool isTimeout = false}) async {
    if (_processingOfferIds.contains(order.id)) return false;
    setState(() {
      _processingOfferIds.add(order.id);
      if (isTimeout) _autoDeclinedIds.add(order.id);
    });
    await NotificationService.resolveOffer(order.id);

    final res = await ApiService.declineOrder(
      order.id,
      widget.phone,
      reason: isTimeout ? 'TIMEOUT_30S' : 'DECLINED',
    );
    if (!mounted) return false;

    _offerReceivedTimeMap.remove(order.id);
    setState(() => _processingOfferIds.remove(order.id));

    final success = res['success'] == true;
    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isTimeout
                ? 'Order ${order.orderNumber} offer expired (30s timeout) — returned to pool.'
                : 'Order ${order.orderNumber} declined.',
          ),
          backgroundColor: isTimeout ? Colors.amber[800] : Colors.grey[800],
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
    return success;
  }

  Future<void> _fetchWallet() async {
    final wallet = await ApiService.getCodWallet();
    if (mounted) {
      setState(() {
        if (wallet.containsKey('unsettledPaise')) {
          _unsettledCollectionPaise = (wallet['unsettledPaise'] as num?)?.toInt() ?? _unsettledCollectionPaise;
        }
        if (wallet.containsKey('settlementLimitPaise')) {
          _settlementLimitPaise = (wallet['settlementLimitPaise'] as num?)?.toInt();
        }
        if (wallet.containsKey('settlementRequired')) {
          _settlementRequired = wallet['settlementRequired'] == true;
        }
      });
    }
  }

  void _toggleAvailability(bool value) async {
    setState(() => _isTogglingAvailability = true);
    final res = await ApiService.updateAvailability(widget.phone, value);
    if (mounted) {
      setState(() {
        _isTogglingAvailability = false;
      });

      if (res['success'] == true) {
        setState(() => _isAvailable = value);
        if (_isAvailable) {
          _initGpsTracking();
        } else {
          _positionStreamSubscription?.cancel();
          setState(() => _isGpsActive = false);
        }

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isAvailable ? 'You are now ONLINE — Live Location Active' : 'You are now OFFLINE — Location Sync Stopped'),
            backgroundColor: _isAvailable ? const Color(0xFF1A365D) : Colors.grey[700],
            duration: const Duration(seconds: 2),
          ),
        );
      } else {
        if (res['statusCode'] == 409 && (res['message']?.toString().toLowerCase().contains('wallet') ?? false)) {
          _fetchWallet();
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Failed to update availability'),
            backgroundColor: const Color(0xFFD42B2B),
          ),
        );
      }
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
                              color: isRead ? Colors.grey : const Color(0xFF0F5128),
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

  Future<void> _showCodWallet() async {
    try {
      final wallet = await ApiService.getCodWallet();
      if (!mounted) return;
      final entries = wallet['transactions'] as List<dynamic>? ?? [];
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.65,
            child: Column(
              children: [
                const SizedBox(height: 16),
                const Text('COD floating wallet', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text('To settle: ₹${((wallet['unsettledPaise'] as num? ?? 0) / 100).toStringAsFixed(2)}'),
                if (wallet['settlementRequired'] == true)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text('Settle collections with admin to receive new orders.', style: TextStyle(color: Colors.red)),
                  ),
                const Divider(),
                Expanded(
                  child: entries.isEmpty
                      ? const Center(child: Text('No COD collections yet.'))
                      : ListView.builder(
                          itemCount: entries.length,
                          itemBuilder: (context, index) {
                            final entry = entries[index] as Map<String, dynamic>;
                            final paise = (entry['amountPaise'] as num? ?? 0).toInt();
                            return ListTile(
                              title: Text(entry['type'] == 'COD_COLLECTION' ? 'COD collected' : 'Settled with admin'),
                              subtitle: Text(entry['occurredAt']?.toString() ?? ''),
                              trailing: Text('${paise >= 0 ? '+' : '-'}₹${(paise.abs() / 100).toStringAsFixed(2)}'),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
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
            TextButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                _showCodWallet();
              },
              icon: const Icon(Icons.payments_outlined),
              label: const Text('View COD floating wallet'),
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
    ApiService.stopSse();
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

  Widget _buildEmergencyButton(IconData icon, String label, String number, Color color) {
    return InkWell(
      onTap: () => _makeCall(number),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const headerGreen = Color(0xFF0F5128);

    return Scaffold(
      backgroundColor: const Color(0xFFFFF9F2),
      appBar: AppBar(
        backgroundColor: headerGreen,
        foregroundColor: Colors.white,
        titleSpacing: 12,
        title: Row(
          children: [
            const Icon(Icons.delivery_dining, size: 26, color: Colors.white),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Parindey Partner',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          '${widget.phone} • ${_partnerName ?? "Rider"}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: Colors.white70),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.star_rounded, color: Color(0xFFF5A623), size: 13),
                      Text(
                        ' ${(_riderRating ?? 5.0).toStringAsFixed(1)} ($_riderRatingCount)',
                        style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            constraints: const BoxConstraints(),
            icon: const Icon(Icons.account_circle, size: 22),
            tooltip: 'Rider Profile',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => ProfileScreen(phone: widget.phone)),
              );
            },
          ),
          IconButton(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            constraints: const BoxConstraints(),
            icon: const Icon(Icons.account_balance_wallet_outlined, size: 22),
            tooltip: 'Rider Earnings',
            onPressed: _showEarningsSheet,
          ),
          Stack(
            alignment: Alignment.center,
            children: [
              IconButton(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                constraints: const BoxConstraints(),
                icon: const Icon(Icons.notifications_outlined, size: 22),
                tooltip: 'In-App Notifications',
                onPressed: _showNotificationsSheet,
              ),
              if (_unreadNotificationCount > 0)
                Positioned(
                  top: 6,
                  right: 4,
                  child: CircleAvatar(
                    radius: 7,
                    backgroundColor: Colors.red,
                    child: Text(
                      '$_unreadNotificationCount',
                      style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
            ],
          ),
          IconButton(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            constraints: const BoxConstraints(),
            icon: const Icon(Icons.refresh, size: 22),
            tooltip: 'Refresh Orders',
            onPressed: () {
              _fetchOrders(force: true);
              _fetchUnreadCount();
              _initGpsTracking();
            },
          ),
          IconButton(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            constraints: const BoxConstraints(),
            icon: const Icon(Icons.logout, size: 22),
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
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          // Emergency Contacts Bar
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            color: Colors.white,
            child: Column(
              children: [
                const Text(
                  'Emergency & Support Contacts',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildEmergencyButton(Icons.local_police_rounded, 'Police (100)', '100', Colors.blue[800]!),
                    _buildEmergencyButton(Icons.support_agent_rounded, 'Our Support', '7974496230', const Color(0xFF0F5128)),
                    _buildEmergencyButton(Icons.medical_services_rounded, 'Ambulance', '108', Colors.red[700]!),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1, thickness: 1),

          if (_verificationStatus == 'PENDING')
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: Colors.amber[100],
              child: const Row(
                children: [
                  Icon(Icons.hourglass_empty, color: Colors.amber, size: 22),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Verification pending. Your registration is under review. You can use your account after admin approval.',
                      style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ),
                ],
              ),
            )
          else if (_verificationStatus == 'REJECTED')
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: Colors.red[100],
              child: const Row(
                children: [
                  Icon(Icons.error_outline, color: Colors.red, size: 22),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Registration rejected. Please contact support for help.',
                      style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),

          if (_settlementRequired)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              color: const Color(0xFFD42B2B),
              child: Row(
                children: [
                  const Icon(Icons.account_balance_wallet, color: Colors.white, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Your floating wallet is full (₹1,000 limit reached). Your ID is disabled.',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Please empty your wallet and clear payment with Admin to get orders.',
                          style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)),
                          child: Text(
                            'Balance: ₹${((_unsettledCollectionPaise ?? 0) / 100).toStringAsFixed(0)} / ₹${((_settlementLimitPaise ?? 100000) / 100).toStringAsFixed(0)}',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          else if (_unsettledCollectionPaise != null && (_settlementLimitPaise ?? 100000) > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: Colors.orange[50],
              child: Row(
                children: [
                  Icon(Icons.account_balance_wallet_outlined, color: Colors.orange[800], size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Floating Wallet: ₹${(_unsettledCollectionPaise! / 100).toStringAsFixed(0)} / ₹${((_settlementLimitPaise ?? 100000) / 100).toStringAsFixed(0)} (Remaining: ₹${(((_settlementLimitPaise ?? 100000) - _unsettledCollectionPaise!) / 100).toStringAsFixed(0)})',
                      style: TextStyle(color: Colors.orange[900], fontSize: 11, fontWeight: FontWeight.bold),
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
                    color: _isAvailable ? const Color(0xFF2E7D32) : Colors.grey[600],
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
                          color: _isAvailable ? const Color(0xFF0F5128) : Colors.grey[800],
                        ),
                      ),
                      Text(
                        _isAvailable ? 'Ready for orders • Background location active 🛵' : 'Turn online to start receiving orders',
                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                      ),
                    ],
                  ),
                ),
                Switch.adaptive(
                  value: _isAvailable,
                  activeColor: const Color(0xFF38B000),
                  onChanged: _isTogglingAvailability ? null : _toggleAvailability,
                ),
              ],
            ),
          ),

          // GPS Location Sync Banner with City Name
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: _isGpsActive ? Colors.blue[50] : Colors.amber[50],
            child: Row(
              children: [
                Icon(
                  _isGpsActive ? Icons.gps_fixed : Icons.gps_not_fixed,
                  size: 18,
                  color: _isGpsActive ? Colors.blue[800] : Color(0xFFB37312),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _isGpsActive && _currentPosition != null
                        ? 'Live GPS Active: ${_currentPosition!.latitude.toStringAsFixed(4)}, ${_currentPosition!.longitude.toStringAsFixed(4)} ($_cityName)'
                        : 'GPS Location Sync Pending / Disabled',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _isGpsActive ? Colors.blue[900] : Color(0xFFB37312),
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

          // Tabs with Pill Count Badges
          TabBar(
            controller: _tabController,
            labelColor: headerGreen,
            unselectedLabelColor: Colors.grey[600],
            indicatorColor: headerGreen,
            indicatorWeight: 3,
            tabs: [
              Tab(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text('Active Orders', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    if (_activeOrders.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: headerGreen,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${_activeOrders.length}',
                          style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.bold),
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
                    const Text('Delivered', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    if (_deliveredOrders.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF38B000),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${_deliveredOrders.length}',
                          style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.bold),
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

    if (_verificationStatus == 'PENDING') {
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
                const Icon(Icons.hourglass_empty, size: 64, color: Colors.amber),
                const SizedBox(height: 12),
                const Text(
                  'Verification pending',
                  style: TextStyle(color: Colors.black87, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 24.0),
                  child: Text(
                    'Delivery orders will appear after your documents are verified.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.black54, fontSize: 14),
                  ),
                ),
                const SizedBox(height: 24),
                TextButton.icon(
                  onPressed: () => _fetchOrders(force: true),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh Status'),
                ),
              ],
            ),
          ),
        ),
      );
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
          final isPending = order.isPendingAcceptance;
          final remSeconds = _getRemainingOfferSeconds(order);

          Color statusColor;
          switch (order.status.toUpperCase()) {
            case 'OUT_FOR_DELIVERY':
            case 'OUT_FOR_PICKUP':
              statusColor = const Color(0xFF2E7D32)!;
              break;
            case 'DELIVERED':
            case 'COMPLETED':
              statusColor = const Color(0xFF38B000)!;
              break;
            case 'ASSIGNED':
            case 'ACCEPTED':
              statusColor = Colors.blue[700]!;
              break;
            case 'CANCELLED':
            case 'REJECTED':
              statusColor = Colors.red[700]!;
              break;
            default:
              statusColor = const Color(0xFF0F5128);
          }

          return Card(
            elevation: 1.5,
            margin: const EdgeInsets.only(bottom: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: isPending ? BorderSide(color: Colors.green[600]!, width: 2) : BorderSide.none,
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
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
                    // Top Row: Order #129b53ff with Copy Icon & Status Pill Badge
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Order ${order.orderNumber}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: const Color(0xFF0B192C)),
                            ),
                            const SizedBox(width: 6),
                            InkWell(
                              onTap: () {
                                Clipboard.setData(ClipboardData(text: order.orderNumber));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Order ID copied!'), duration: Duration(seconds: 1)),
                                );
                              },
                              child: Icon(Icons.copy_rounded, size: 16, color: Colors.grey[600]),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: isPending ? Colors.red[50] : statusColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: isPending ? Colors.red[300]! : statusColor.withValues(alpha: 0.5)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isPending ? Icons.alarm : Icons.two_wheeler_outlined,
                                size: 14,
                                color: isPending ? Colors.red[800] : statusColor,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                isPending ? 'OFFER (${remSeconds}s)' : order.status.replaceAll('_', ' '),
                                style: TextStyle(
                                  color: isPending ? Colors.red[800] : statusColor,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Divider(height: 1, color: Colors.black12),
                    const SizedBox(height: 12),

                    // Dotted Timeline Node Section: Restaurant Pickup -> Customer Drop
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Column(
                          children: [
                            const Icon(Icons.storefront_outlined, color: Color(0xFF0F5128), size: 22),
                            Container(
                              width: 1.5,
                              height: 28,
                              margin: const EdgeInsets.symmetric(vertical: 2),
                              child: LayoutBuilder(
                                builder: (ctx, constraints) {
                                  return Column(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: List.generate(
                                      5,
                                      (_) => SizedBox(
                                        width: 1.5,
                                        height: 3,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(color: Colors.grey[400]),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            const Icon(Icons.location_on, color: Colors.blue, size: 22),
                          ],
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Pickup Store Name & Address
                              Text(
                                order.restaurantName,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: const Color(0xFF0B192C)),
                              ),
                              Text(
                                order.restaurantAddress.isNotEmpty ? order.restaurantAddress : 'Indore',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Colors.grey[600], fontSize: 13),
                              ),
                              const SizedBox(height: 14),

                              // Customer Drop Name & Address
                              Text(
                                order.customerName,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: const Color(0xFF0B192C)),
                              ),
                              Text(
                                order.customerAddress.isNotEmpty ? order.customerAddress : 'Indore, Madhya Pradesh',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Colors.grey[600], fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),
                    const Divider(height: 1, color: Colors.black12),
                    const SizedBox(height: 12),

                    // Bottom Row: Wallet Icon + Amount + Mode | View Details ->
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              const Icon(Icons.account_balance_wallet_outlined, color: Color(0xFF1A365D), size: 20),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '₹${order.totalAmount.toStringAsFixed(2)} • ${order.paymentMethod.replaceAll("_", " ")}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0B192C)),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'View Details',
                              style: TextStyle(color: Color(0xFF1A365D), fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            SizedBox(width: 2),
                            Icon(Icons.arrow_forward_rounded, color: Color(0xFF1A365D), size: 16),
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

class RiderOfferSheet extends StatefulWidget {
  final OrderModel order;
  final int Function(OrderModel) getRemainingSeconds;
  final Future<bool> Function(OrderModel) onAccept;
  final Future<bool> Function(OrderModel) onDecline;

  const RiderOfferSheet({
    super.key,
    required this.order,
    required this.getRemainingSeconds,
    required this.onAccept,
    required this.onDecline,
  });

  @override
  State<RiderOfferSheet> createState() => _RiderOfferSheetState();
}

class _RiderOfferSheetState extends State<RiderOfferSheet> {
  Timer? _timer;
  double _progress = 0;
  bool _processing = false;
  bool _closing = false;

  void _closeOffer() {
    if (_closing || !mounted) return;
    final route = ModalRoute.of(context);
    final navigator = route?.navigator;
    if (route == null || navigator == null || !route.isActive) return;
    _closing = true;
    _timer?.cancel();
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  Future<void> _respond({required bool accept}) async {
    if (_closing || _processing || widget.getRemainingSeconds(widget.order) <= 0) return;
    setState(() => _processing = true);
    final success = await (accept ? widget.onAccept(widget.order) : widget.onDecline(widget.order));
    if (!mounted) return;
    if (success || widget.getRemainingSeconds(widget.order) <= 0) {
      _closeOffer();
    } else {
      setState(() {
        _processing = false;
        _progress = 0;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _closing) return;
      if (!_processing && widget.getRemainingSeconds(widget.order) <= 0) {
        _closeOffer();
      } else {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remSeconds = widget.getRemainingSeconds(widget.order);

    final pickupKm = widget.order.pickupDistanceKm;
    final dropKm = widget.order.dropDistanceKm;
    final etaMins = widget.order.pickupEtaMinutes;
    final double estimatedEarnings = widget.order.riderPay ?? 40.0;
    final canAccept = !_closing && !_processing && remSeconds > 0;
    final pickup = pickupKm == null ? '—' : '${pickupKm.toStringAsFixed(1)} km';
    final drop = dropKm == null ? '—' : '${dropKm.toStringAsFixed(2)} km';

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
                color: const Color(0xFFFFF9F2),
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
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
                color: const Color(0xFF0B192C),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Pickup: $pickup  |  Drop: $drop',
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
                widget.order.restaurantName,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF0B192C),
                ),
              ),
            ),
            const SizedBox(height: 4),
            if (widget.order.restaurantAddress.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  widget.order.restaurantAddress,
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
                  etaMins == null ? 'Pickup time unavailable' : 'About $etaMins min to pickup',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: Colors.grey[600],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),

            // Slider Accept Button
            LayoutBuilder(
              builder: (context, constraints) {
                const thumbSize = 48.0;
                const inset = 6.0;
                final travel = (constraints.maxWidth - thumbSize - 2 * inset)
                    .clamp(1.0, double.infinity);
                return GestureDetector(
                  key: const ValueKey('accept-order-slider'),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onTap: canAccept ? () => _respond(accept: true) : null,
                  onHorizontalDragUpdate: canAccept
                      ? (details) {
                          setState(() {
                            _progress = (_progress + details.delta.dx / travel)
                                .clamp(0.0, 1.0);
                          });
                        }
                      : null,
                  onHorizontalDragCancel: canAccept
                      ? () => setState(() => _progress = 0)
                      : null,
                  onHorizontalDragEnd: canAccept
                      ? (_) {
                          if (_progress >= 0.3) {
                            setState(() => _progress = 1);
                            _respond(accept: true);
                          } else {
                            setState(() => _progress = 0);
                          }
                        }
                      : null,
                  child: Container(
                    height: 60,
                    decoration: BoxDecoration(
                      color: const Color(0xFF38B000),
                      borderRadius: BorderRadius.circular(30),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Center(
                          child: _processing
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2.5,
                                  ),
                                )
                              : Opacity(
                                  opacity: (1 - _progress * 1.5).clamp(0.0, 1.0),
                                  child: const Text(
                                    'Accept order',
                                    style: TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                        ),
                        Positioned(
                          left: inset + _progress * travel,
                          child: Container(
                            width: thumbSize,
                            height: thumbSize,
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
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),

            const SizedBox(height: 10),
            // Decline Button
            TextButton(
              onPressed: canAccept ? () => _respond(accept: false) : null,
              child: Text(
                'Decline offer',
                style: TextStyle(color: Colors.grey[600], fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
