import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import 'login_screen.dart';

class ProfileScreen extends StatefulWidget {
  final String phone;

  const ProfileScreen({super.key, required this.phone});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  DeliveryPartnerModel? _partner;
  Map<String, dynamic>? _earningsData;
  bool _isLoading = true;
  int _loadGeneration = 0;
  double? _rating;
  Timer? _refresh;
  StreamSubscription<Map<String, dynamic>>? _updates;
  int? _unsettledPaise;
  bool _settlementRequired = false;

  @override
  void initState() {
    super.initState();
    _loadProfileData();
    _updates = ApiService.connectNotificationSse(widget.phone).listen((event) {
      if (!const {'INIT', 'PING', 'HEARTBEAT', 'KEEP_ALIVE'}.contains(event['eventType'])) {
        _loadProfileData();
      }
    });
    _refresh = Timer.periodic(const Duration(seconds: 25), (_) => _loadProfileData());
  }

  @override
  void dispose() {
    _updates?.cancel();
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _loadProfileData() async {
    final generation = ++_loadGeneration;

    final profileRequest = ApiService.getProfile(widget.phone);
    final earnings = await ApiService.getRiderEarningsByPhone(widget.phone);

    final profileJson = await profileRequest;
    if (mounted && generation == _loadGeneration) {
      setState(() {
        if (profileJson != null) {
          _partner = DeliveryPartnerModel.fromJson(profileJson);
          _rating = (profileJson['rating'] as num?)?.toDouble();
          _unsettledPaise = (profileJson['unsettledCollectionPaise'] as num?)?.toInt();
          _settlementRequired = profileJson['settlementRequired'] == true;
        }
        if (earnings != null) _earningsData = earnings;
        _isLoading = false;
      });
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

  @override
  Widget build(BuildContext context) {
    const primaryColor = Colors.deepOrange;

    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        title: const Text('Rider Profile & Account'),
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadProfileData,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Rider Profile Header Card
                  Card(
                    elevation: 2,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          CircleAvatar(
                            radius: 36,
                            backgroundColor: Colors.deepOrange[100],
                            child: const Icon(Icons.person, size: 44, color: Colors.deepOrange),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _partner?.name.isNotEmpty == true ? _partner!.name : 'Delivery Partner',
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.phone,
                            style: TextStyle(fontSize: 14, color: Colors.grey[600]),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                decoration: BoxDecoration(
                                  color: (_partner?.isAvailable == true) ? Colors.green[50] : Colors.grey[200],
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: (_partner?.isAvailable == true) ? Colors.green : Colors.grey,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 4,
                                      backgroundColor: (_partner?.isAvailable == true) ? Colors.green : Colors.grey,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      (_partner?.isAvailable == true) ? 'ONLINE' : 'OFFLINE',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: (_partner?.isAvailable == true) ? Colors.green[800] : Colors.grey[800],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                decoration: BoxDecoration(
                                  color: Colors.amber[50],
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: Colors.amber[700]!),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.star_rounded, color: Colors.amber, size: 16),
                                    const SizedBox(width: 4),
                                    Text(
                                      _rating == null ? 'Rating unavailable' : '${_rating!.toStringAsFixed(1)} Rider Rating',
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black87),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Earnings & Delivery Stats Card
                  Card(
                    elevation: 2,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.account_balance_wallet, color: Colors.green),
                              SizedBox(width: 8),
                              Text(
                                'Earnings & Performance',
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                          const Divider(height: 20),
                          Row(
                            children: [
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: Colors.green[50],
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text('Total Earnings', style: TextStyle(fontSize: 12, color: Colors.grey)),
                                      const SizedBox(height: 4),
                                      Text(
                                        _earningsData == null ? '—' : '₹${(_earningsData!['totalEarnings'] as num).toStringAsFixed(2)}',
                                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.green),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: Colors.blue[50],
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text('Deliveries Done', style: TextStyle(fontSize: 12, color: Colors.grey)),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${_earningsData?['totalDeliveries'] ?? '—'}',
                                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.blue),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Cash Collection & Settlement Card
                  if (_unsettledPaise != null && _unsettledPaise! > 0) ...[
                    Card(
                      elevation: 2,
                      color: _settlementRequired ? Colors.red[50] : Colors.amber[50],
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  _settlementRequired ? Icons.warning_amber_rounded : Icons.payments,
                                  color: _settlementRequired ? Colors.red[800] : Colors.amber[900],
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Cash Collection & Settlement',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: _settlementRequired ? Colors.red[900] : Colors.amber[900],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Unsettled Cash Collected: ₹${((_unsettledPaise ?? 0) / 100).toStringAsFixed(2)}',
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                            ),
                            if (_settlementRequired) ...[
                              const SizedBox(height: 4),
                              const Text(
                                'Settlement limit reached! Deposit collected cash to receive new order assignments.',
                                style: TextStyle(color: Colors.red, fontSize: 12),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Personal & Vehicle Details Card
                  Card(
                    elevation: 2,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.badge, color: Colors.deepOrange),
                              SizedBox(width: 8),
                              Text(
                                'Personal & Vehicle Information',
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                          const Divider(height: 24),
                          _buildDetailRow(
                            icon: Icons.location_city,
                            title: 'Assigned City',
                            value: _partner?.cityName ?? 'Shamli',
                          ),
                          _buildDetailRow(
                            icon: Icons.two_wheeler,
                            title: 'Vehicle Number',
                            value: _partner?.vehicleNumber ?? 'UP-19-AB-1234',
                          ),
                          _buildDetailRow(
                            icon: Icons.card_membership,
                            title: 'Driving License No.',
                            value: _partner?.drivingLicenseNumber ?? 'DL-987654321',
                          ),
                          _buildDetailRow(
                            icon: Icons.cake,
                            title: 'Rider Age',
                            value: _partner?.age != null ? '${_partner!.age} years' : '24 years',
                          ),
                          _buildDetailRow(
                            icon: Icons.verified_user,
                            title: 'Approval Status',
                            value: _partner?.status ?? 'APPROVED',
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Logout Button
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red[700],
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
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
                    icon: const Icon(Icons.logout),
                    label: const Text('Logout Account', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildDetailRow({required IconData icon, required String title, required String value}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Colors.grey[600]),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: TextStyle(fontSize: 14, color: Colors.grey[700]),
            ),
          ),
          Text(
            value,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.black87),
          ),
        ],
      ),
    );
  }
}
