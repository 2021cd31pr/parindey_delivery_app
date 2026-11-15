import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import '../services/api_service.dart';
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
  }

  @override
  void dispose() {
    _tabController.dispose();
    _locationTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadPartnerInfo() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _partnerName = prefs.getString('partner_name') ?? 'Rider';
    });
  }

  Future<void> _initGpsTracking() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        return;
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

      // Sync position to backend
      _syncLocation(position.latitude, position.longitude);

      // Periodic 30-second sync while online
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
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Orders',
            onPressed: () {
              _fetchOrders();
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
                        const Icon(Icons.storefront, color: Colors.deepOrange, size: 20),
                        const SizedBox(width: 8),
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
