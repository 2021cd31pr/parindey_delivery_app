import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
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

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isAvailable = true;
  bool _isTogglingAvailability = false;
  List<OrderModel> _orders = [];
  bool _isLoadingOrders = true;
  String? _partnerName;

  // Notification State
  int _unreadNotificationCount = 0;
  List<Map<String, dynamic>> _notifications = [];
  StreamSubscription? _sseSubscription;
  StreamSubscription<RemoteMessage>? _fcmSubscription;

  // GPS Tracking State
  Position? _currentPosition;
  bool _isGpsActive = false;
  Timer? _locationTimer;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadPartnerInfo();
    _fetchOrders();
    _initGpsTracking();
    _initNotifications();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _locationTimer?.cancel();
    _sseSubscription?.cancel();
    _fcmSubscription?.cancel();
    super.dispose();
  }

  Future<void> _loadPartnerInfo() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _partnerName = prefs.getString('partner_name') ?? 'Rider';
    });
  }

  Future<void> _initNotifications() async {
    _fetchUnreadCount();
    _connectSse();

    // Listen to FCM messages for immediate UI refresh
    _fcmSubscription = NotificationService.onMessageStream?.listen((message) {
      if (mounted) {
        _fetchUnreadCount();
        _fetchOrders();
      }
    });

    // Register FCM Token with backend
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
      if (mounted) {
        _fetchUnreadCount();
        _fetchOrders();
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
      _locationTimer = Timer.periodic(const Duration(seconds: 30), (timer) async {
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

  Future<void> _fetchOrders() async {
    setState(() => _isLoadingOrders = true);
    final orders = await ApiService.getAssignedOrders(widget.phone);
    if (mounted) {
      setState(() {
        _orders = orders;
        _isLoadingOrders = false;
      });
    }
  }

  void _toggleAvailability(bool value) async {
    setState(() => _isTogglingAvailability = true);
    await ApiService.updateAvailability(widget.phone, value);
    if (mounted) {
      setState(() {
        _isTogglingAvailability = false;
        _isAvailable = value;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isAvailable ? 'You are now ONLINE' : 'You are now OFFLINE'),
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
      return s != 'DELIVERED' && s != 'CANCELLED' && s != 'COMPLETED';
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
            Text(
              '${widget.phone} • ${_partnerName ?? "Rider"}',
              style: const TextStyle(fontSize: 12, color: Colors.white70),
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
              _fetchOrders();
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
                        _isAvailable ? 'Ready to receive order assignments' : 'Turn online to start receiving orders',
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
    if (_isLoadingOrders) {
      return const Center(child: CircularProgressIndicator());
    }

    if (list.isEmpty) {
      return RefreshIndicator(
        onRefresh: _fetchOrders,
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
                  onPressed: _fetchOrders,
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
      onRefresh: _fetchOrders,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: list.length,
        itemBuilder: (context, index) {
          final order = list[index];
          final statusColor = _getStatusColor(order.status);

          return Card(
            elevation: 2,
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                _fetchOrders();
              },
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header: Order ID & Status Badge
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
                            order.status.replaceAll('_', ' '),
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

                    // Restaurant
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

                    // Customer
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

                    // Footer: Total Amount & View Details Arrow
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
