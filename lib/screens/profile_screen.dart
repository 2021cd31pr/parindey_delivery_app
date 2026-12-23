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
  int _ratingCount = 1;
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
          _ratingCount = (profileJson['ratingCount'] as num?)?.toInt() ?? 1;
          _unsettledPaise = (profileJson['unsettledCollectionPaise'] as num?)?.toInt();
          _settlementRequired = profileJson['settlementRequired'] == true;
        }
        _earningsData = earnings;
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
    const headerGreen = Color(0xFF0F5128);

    final String name = _partner?.name.isNotEmpty == true ? _partner!.name : 'Delivery Partner';
    final String city = _partner?.cityName ?? 'Indore';
    final String vehicle = _partner?.vehicleNumber ?? 'UP-19-AB-1234';
    final String license = _partner?.drivingLicenseNumber ?? 'DL-987654321';
    final double ratingVal = _rating ?? 5.0;
    final bool isOnline = _partner?.isAvailable ?? true;

    final String totalEarnings = _earningsData?['totalEarnings']?.toString() ?? '0.00';
    final String totalDeliveries = _earningsData?['totalDeliveries']?.toString() ?? '0';
    final String floatingCash = ((_unsettledPaise ?? 0) / 100.0).toStringAsFixed(2);

    return Scaffold(
      backgroundColor: const Color(0xFFFFF9F2),
      appBar: AppBar(
        title: const Text('Rider Profile', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: headerGreen,
        foregroundColor: Colors.white,
        elevation: 0,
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
              child: Column(
                children: [
                  // Swiggy Header Banner Card
                  Container(
                    width: double.infinity,
                    color: headerGreen,
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
                    child: Column(
                      children: [
                        Stack(
                          alignment: Alignment.bottomRight,
                          children: [
                            CircleAvatar(
                              radius: 42,
                              backgroundColor: Colors.white,
                              child: CircleAvatar(
                                radius: 39,
                                backgroundColor: Colors.green[100],
                                child: Text(
                                  name.isNotEmpty ? name[0].toUpperCase() : 'R',
                                  style: const TextStyle(fontSize: 36, fontWeight: FontWeight.bold, color: headerGreen),
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.all(3),
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.verified, color: Colors.green, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          name,
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Rider Phone: ${widget.phone}',
                          style: const TextStyle(fontSize: 13, color: Colors.white70),
                        ),
                        const SizedBox(height: 12),

                        // Pill Badges: Rating & Hub Location
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF5A623),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.star_rounded, color: Color(0xFF0B192C), size: 16),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${ratingVal.toStringAsFixed(1)} ($_ratingCount)',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.white24,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.location_on_outlined, color: Colors.white, size: 16),
                                  const SizedBox(width: 4),
                                  Text(
                                    '$city Hub',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Duty Status Toggle Card
                        Card(
                          elevation: 1.5,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: isOnline ? Colors.green[50] : Colors.grey[200],
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    isOnline ? Icons.two_wheeler : Icons.do_not_disturb_on,
                                    color: isOnline ? headerGreen : Colors.grey[600],
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        isOnline ? 'Duty Status: ONLINE 🛵' : 'Duty Status: OFFLINE',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                          color: isOnline ? headerGreen : Colors.grey[800],
                                        ),
                                      ),
                                      Text(
                                        isOnline ? 'On Duty — Receiving Live Orders' : 'Off Duty — Turn online to get orders',
                                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                                      ),
                                    ],
                                  ),
                                ),
                                Switch.adaptive(
                                  value: isOnline,
                                  activeColor: const Color(0xFF38B000),
                                  onChanged: (val) async {
                                    await ApiService.updateAvailability(widget.phone, val);
                                    _loadProfileData();
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Swiggy 2x2 Performance Metrics Grid
                        const Text(
                          'PERFORMANCE & EARNINGS',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 0.8),
                        ),
                        const SizedBox(height: 10),

                        Row(
                          children: [
                            Expanded(
                              child: _buildMetricTile(
                                icon: Icons.account_balance_wallet_outlined,
                                title: 'Total Earnings',
                                value: '₹$totalEarnings',
                                color: const Color(0xFF38B000)!,
                                bgColor: Colors.green[50]!,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildMetricTile(
                                icon: Icons.check_circle_outline,
                                title: 'Deliveries Done',
                                value: totalDeliveries,
                                color: Colors.blue[700]!,
                                bgColor: Colors.blue[50]!,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        Row(
                          children: [
                            Expanded(
                              child: _buildMetricTile(
                                icon: Icons.payments_outlined,
                                title: 'Floating Cash',
                                value: '₹$floatingCash',
                                color: _settlementRequired ? Colors.red[700]! : Color(0xFFD48B1B)!,
                                bgColor: _settlementRequired ? Colors.red[50]! : Colors.amber[50]!,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildMetricTile(
                                icon: Icons.thumb_up_alt_outlined,
                                title: 'Acceptance Rate',
                                value: '100%',
                                color: Colors.teal[700]!,
                                bgColor: Colors.teal[50]!,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // Settlement Warning Card if Settlement Required
                        if (_settlementRequired) ...[
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.red[50],
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: Colors.red[300]!),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.warning_amber_rounded, color: Colors.red, size: 24),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Cash Settlement Required!',
                                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.red[900]),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Your collected floating cash is ₹$floatingCash. Deposit cash to Master Admin to resume receiving order assignments.',
                                  style: TextStyle(fontSize: 13, color: Colors.red[800]),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],

                        // Personal & Vehicle Info Section
                        const Text(
                          'RIDER DETAILS & DOCUMENTS',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 0.8),
                        ),
                        const SizedBox(height: 10),

                        Card(
                          elevation: 1.5,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              children: [
                                _buildDetailItem(
                                  icon: Icons.two_wheeler_outlined,
                                  title: 'Vehicle Number',
                                  value: vehicle,
                                ),
                                const Divider(height: 20),
                                _buildDetailItem(
                                  icon: Icons.badge_outlined,
                                  title: 'Driving License',
                                  value: license,
                                ),
                                const Divider(height: 20),
                                _buildDetailItem(
                                  icon: Icons.location_city_outlined,
                                  title: 'Assigned Hub City',
                                  value: city,
                                ),
                                const Divider(height: 20),
                                _buildDetailItem(
                                  icon: Icons.verified_user_outlined,
                                  title: 'Account Approval Status',
                                  value: _partner?.status ?? 'APPROVED ✅',
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Support & Assistance Card
                        Card(
                          elevation: 1.5,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          child: ListTile(
                            leading: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(color: Colors.blue[50], shape: BoxShape.circle),
                              child: const Icon(Icons.support_agent_rounded, color: Colors.blue),
                            ),
                            title: const Text('Parindey Support & Help', style: TextStyle(fontWeight: FontWeight.bold)),
                            subtitle: const Text('24/7 Delivery Partner Assistance'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Support line: Call 1800-PARINDEY for emergency rider assistance')),
                              );
                            },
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
                                title: const Text('Logout Shift'),
                                content: const Text('Are you sure you want to log out of your rider account?'),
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
                          label: const Text('LOGOUT SHIFT', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                        ),
                        const SizedBox(height: 20),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildMetricTile({
    required IconData icon,
    required String title,
    required String value,
    required Color color,
    required Color bgColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 10),
          Text(title, style: TextStyle(fontSize: 12, color: Colors.grey[700], fontWeight: FontWeight.w500)),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: color),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailItem({required IconData icon, required String title, required String value}) {
    return Row(
      children: [
        Icon(icon, size: 22, color: const Color(0xFF0F5128)),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            title,
            style: TextStyle(fontSize: 14, color: Colors.grey[700]),
          ),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: const Color(0xFF0B192C)),
        ),
      ],
    );
  }
}
