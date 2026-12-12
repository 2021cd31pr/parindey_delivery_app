import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/models.dart';
import '../services/api_service.dart';

class OrderDetailScreen extends StatefulWidget {
  final String orderId;
  final String phone;
  final OrderModel? initialOrder;

  const OrderDetailScreen({
    super.key,
    required this.orderId,
    required this.phone,
    this.initialOrder,
  });

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  OrderModel? _order;
  bool _isLoading = true;
  bool _isUpdatingStatus = false;
  Timer? _offerCountdownTimer;
  StreamSubscription? _sseSubscription;
  DateTime? _lastFetchTime;

  @override
  void initState() {
    super.initState();
    if (widget.initialOrder != null) {
      _order = widget.initialOrder;
      _isLoading = false;
      if (_order!.isPendingAcceptance) {
        _startOfferTimer();
      }
    }
    _fetchDetail(silent: _order != null, force: true);
    _listenLiveUpdates();
  }

  @override
  void dispose() {
    _offerCountdownTimer?.cancel();
    _sseSubscription?.cancel();
    super.dispose();
  }

  void _listenLiveUpdates() {
    _sseSubscription?.cancel();
    _sseSubscription = ApiService.connectNotificationSse(widget.phone).listen((data) {
      final eventType = data['eventType']?.toString().toUpperCase() ?? '';
      // Filter out keep-alive PING / INIT / HEARTBEAT events to prevent frequent refreshing
      if (eventType == 'PING' || eventType == 'HEARTBEAT' || eventType == 'KEEP_ALIVE' || eventType == 'INIT') {
        return;
      }
      if (mounted) {
        _fetchDetail(silent: true);
      }
    });
  }

  void _startOfferTimer() {
    _offerCountdownTimer?.cancel();
    _offerCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _order == null) return;

      if (_order!.remainingOfferSeconds <= 0) {
        timer.cancel();
        if (_order!.isPendingAcceptance) _fetchDetail(silent: true, force: true);
      } else {
        setState(() {});
      }
    });
  }

  Future<void> _fetchDetail({bool silent = false, bool force = false}) async {
    final now = DateTime.now();
    if (!force && _lastFetchTime != null && now.difference(_lastFetchTime!).inSeconds < 8) {
      return; // Throttled: Don't fetch details more than once every 8 seconds
    }
    _lastFetchTime = now;

    if (_order == null && !silent) {
      setState(() => _isLoading = true);
    }

    final freshOrder = await ApiService.getOrderDetails(widget.orderId);
    if (mounted) {
      setState(() {
        if (freshOrder != null) {
          _order = freshOrder;
          if (_order!.isPendingAcceptance && (_offerCountdownTimer == null || !_offerCountdownTimer!.isActive)) {
            _startOfferTimer();
          }
        }
        _isLoading = false;
      });
    }
  }

  Future<void> _makeCall(String phoneNumber) async {
    if (phoneNumber.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Phone number not available')),
      );
      return;
    }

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

  Future<void> _openNavigation(double? lat, double? lng, String address) async {
    Uri mapUri;
    if (lat != null && lng != null && lat != 0.0 && lng != 0.0) {
      mapUri = Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving');
    } else if (address.isNotEmpty) {
      final encodedAddress = Uri.encodeComponent(address);
      mapUri = Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$encodedAddress&travelmode=driving');
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Navigation location coordinates or address not available')),
      );
      return;
    }

    try {
      if (await canLaunchUrl(mapUri)) {
        await launchUrl(mapUri, mode: LaunchMode.externalApplication);
      } else {
        await launchUrl(mapUri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open map navigation')),
        );
      }
    }
  }

  Future<void> _promptMarkAsDelivered() async {
    var otp = '';
    var verifying = false;
    String? error;
    final payment = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Verify delivery OTP'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Ask the customer for their 4-digit delivery OTP.'),
              TextField(
                autofocus: true,
                enabled: !verifying,
                keyboardType: TextInputType.number,
                maxLength: 4,
                decoration: const InputDecoration(labelText: 'Delivery OTP'),
                onChanged: (value) => update(() {
                  otp = value.trim();
                  error = null;
                }),
              ),
              if (error != null)
                Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: verifying ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: !RegExp(r'^\d{4}$').hasMatch(otp) || verifying ? null : () async {
                update(() => verifying = true);
                final result = await ApiService.verifyDeliveryOtp(widget.orderId, otp);
                if (!dialogContext.mounted) return;
                if (result['success'] == true) {
                  Navigator.pop(dialogContext, result);
                } else {
                  update(() {
                    verifying = false;
                    error = result['message']?.toString() ?? 'Could not verify OTP.';
                  });
                }
              },
              child: Text(verifying ? 'Verifying…' : 'Verify OTP'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || payment == null) return;

    final amountPaise = (payment['amountPaise'] as num).toInt();
    if (amountPaise > 0) {
      final completed = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => _DeliveryPaymentScreen(
            orderId: widget.orderId,
            otp: otp,
            amountPaise: amountPaise,
            upiId: payment['upiId']?.toString(),
            riderName: payment['riderName']?.toString() ?? 'Parindey Rider',
          ),
        ),
      );
      if (!mounted || completed != true) return;
    } else {
      setState(() => _isUpdatingStatus = true);
      final result = await ApiService.updateOrderStatus(widget.orderId, 'DELIVERED', otp: otp);
      if (!mounted) return;
      setState(() => _isUpdatingStatus = false);
      if (result['success'] != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result['message']?.toString() ?? 'Could not complete delivery.')),
        );
        return;
      }
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Order marked as delivered.')),
    );
    await _fetchDetail(force: true);
  }


  Future<void> _performStatusUpdate(String newStatus) async {
    if (_isUpdatingStatus) return;
    final order = _order;
    if (order == null) return;
    setState(() => _isUpdatingStatus = true);

    final result = switch (newStatus) {
      'ACCEPTED' => await ApiService.acceptOrder(order.id, widget.phone),
      'REJECTED' => await ApiService.declineOrder(order.id, widget.phone),
      _ => await ApiService.updateOrderStatus(order.id, newStatus),
    };
    if (!mounted) return;
    setState(() => _isUpdatingStatus = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(result['message']?.toString() ?? 'Could not update order.'),
      backgroundColor: result['success'] == true ? Colors.green[700] : Colors.red[700],
    ));
    if (result['success'] == true && newStatus == 'REJECTED') {
      Navigator.pop(context);
      return;
    }
    await _fetchDetail(force: true);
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

    final isDelivered = _order != null &&
        (_order!.status.toUpperCase() == 'DELIVERED' || _order!.status.toUpperCase() == 'COMPLETED');

    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        title: Text(_order != null ? 'Order #${_order!.orderNumber}' : 'Order Details'),
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => _fetchDetail(silent: false, force: true),
          ),
        ],
      ),
      body: _isLoading && _order == null
          ? const Center(child: CircularProgressIndicator())
          : _order == null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.error_outline, size: 48, color: Colors.grey),
                      const SizedBox(height: 12),
                      const Text('Could not load order details'),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: () => _fetchDetail(silent: false, force: true),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Status Banner
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: _getStatusColor(_order!.status).withOpacity(0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _getStatusColor(_order!.status)),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isDelivered
                                  ? Icons.check_circle
                                  : _order!.status.toUpperCase() == 'OUT_FOR_DELIVERY'
                                      ? Icons.two_wheeler
                                      : Icons.access_time_filled,
                              color: _getStatusColor(_order!.status),
                              size: 28,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'CURRENT ORDER STATUS',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey),
                                  ),
                                  Text(
                                    _order!.status.replaceAll('_', ' '),
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: _getStatusColor(_order!.status),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Section 1: Pickup Restaurant Info & Actions
                      Card(
                        elevation: 2,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        child: Padding(
                          padding: const EdgeInsets.all(16.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color: Colors.deepOrange[50],
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.storefront, color: Colors.deepOrange),
                                  ),
                                  const SizedBox(width: 10),
                                  const Text(
                                    'PICKUP RESTAURANT',
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _order!.restaurantName,
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                              ),
                              if (_order!.restaurantAddress.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  _order!.restaurantAddress,
                                  style: TextStyle(color: Colors.grey[700], fontSize: 13),
                                ),
                              ],
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.deepOrange,
                                        side: const BorderSide(color: Colors.deepOrange),
                                        padding: const EdgeInsets.symmetric(vertical: 12),
                                      ),
                                      onPressed: () => _makeCall(_order!.restaurantPhone),
                                      icon: const Icon(Icons.call),
                                      label: const Text('Call Shop'),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.deepOrange,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(vertical: 12),
                                      ),
                                      onPressed: () => _openNavigation(
                                        _order!.restaurantLatitude,
                                        _order!.restaurantLongitude,
                                        _order!.restaurantAddress,
                                      ),
                                      icon: const Icon(Icons.navigation),
                                      label: const Text('Navigate'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Section 2: Delivery Customer Info & Actions
                      Card(
                        elevation: 2,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        child: Padding(
                          padding: const EdgeInsets.all(16.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color: Colors.blue[50],
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.person_pin_circle, color: Colors.blue),
                                  ),
                                  const SizedBox(width: 10),
                                  const Text(
                                    'CUSTOMER DROP LOCATION',
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _order!.customerName,
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                              ),
                              if (_order!.customerAddress.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  _order!.customerAddress,
                                  style: TextStyle(color: Colors.grey[700], fontSize: 13),
                                ),
                              ],
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.blue[800],
                                        side: BorderSide(color: Colors.blue[800]!),
                                        padding: const EdgeInsets.symmetric(vertical: 12),
                                      ),
                                      onPressed: () => _makeCall(_order!.customerPhone),
                                      icon: const Icon(Icons.call),
                                      label: const Text('Call Customer'),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.blue[800],
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(vertical: 12),
                                      ),
                                      onPressed: () => _openNavigation(
                                        _order!.customerLatitude,
                                        _order!.customerLongitude,
                                        _order!.customerAddress,
                                      ),
                                      icon: const Icon(Icons.directions),
                                      label: const Text('Drop Route'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Section 3: Order Items & Payment Details
                      Card(
                        elevation: 2,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        child: Padding(
                          padding: const EdgeInsets.all(16.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'ORDER ITEMS',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
                              ),
                              const SizedBox(height: 10),
                              if (_order!.items.isEmpty)
                                const Text('Standard Delivery Package', style: TextStyle(fontStyle: FontStyle.italic))
                              else
                                ..._order!.items.map(
                                  (item) => Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 4.0),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          '${item.quantity}x ${item.itemName}',
                                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                                        ),
                                        Text(
                                          '₹${(item.price * item.quantity).toStringAsFixed(2)}',
                                          style: const TextStyle(fontWeight: FontWeight.w500),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              const Divider(height: 24),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text('Payment Mode', style: TextStyle(color: Colors.grey, fontSize: 12)),
                                      Text(
                                        _order!.paymentMethod,
                                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                      ),
                                    ],
                                  ),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      const Text('Total Amount', style: TextStyle(color: Colors.grey, fontSize: 12)),
                                      Text(
                                        '₹${_order!.totalAmount.toStringAsFixed(2)}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 18,
                                          color: primaryColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),

                      // Status Update Action Buttons
                      if (_order!.isPendingAcceptance) ...[
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.red[50],
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.red[400]!, width: 1.5),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.alarm_on_rounded, color: Colors.red, size: 28),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'NEW TASK ASSIGNED',
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.red),
                                        ),
                                        Text(
                                          'Respond in ${_order!.remainingOfferSeconds} seconds',
                                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.red),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.red[800],
                                        side: BorderSide(color: Colors.red[800]!),
                                        padding: const EdgeInsets.symmetric(vertical: 14),
                                      ),
                                      onPressed: _isUpdatingStatus ? null : () => _performStatusUpdate('REJECTED'),
                                      icon: const Icon(Icons.close),
                                      label: const Text('Reject Offer'),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.green[700],
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(vertical: 14),
                                      ),
                                      onPressed: _isUpdatingStatus ? null : () => _performStatusUpdate('ACCEPTED'),
                                      icon: _isUpdatingStatus
                                          ? const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                            )
                                          : const Icon(Icons.check_circle),
                                      label: Text(
                                        _isUpdatingStatus
                                            ? 'Processing...'
                                            : 'Accept Delivery (${_order!.remainingOfferSeconds}s)',
                                        style: const TextStyle(fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ] else if (!isDelivered && _order!.status.toUpperCase() != 'CANCELLED' && _order!.status.toUpperCase() != 'REJECTED') ...[
                        if (_order!.status.toUpperCase() != 'OUT_FOR_DELIVERY') ...[
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.orange[800],
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: _isUpdatingStatus ? null : () => _performStatusUpdate('OUT_FOR_DELIVERY'),
                            child: _isUpdatingStatus
                                ? const SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                  )
                                : const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.two_wheeler, color: Colors.white),
                                      SizedBox(width: 8),
                                      Text(
                                        'Order Picked Up - Out for Delivery',
                                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                                      ),
                                    ],
                                  ),
                          ),
                          const SizedBox(height: 12),
                        ],

                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green[700],
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            elevation: 3,
                          ),
                          onPressed: _isUpdatingStatus ? null : _promptMarkAsDelivered,
                          icon: _isUpdatingStatus
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                )
                              : const Icon(Icons.check_circle_outline, size: 24),
                          label: Text(
                            _isUpdatingStatus ? 'Updating Status...' : 'Mark as Delivered',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ] else ...[
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.green[50],
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.green[300]!),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.task_alt, color: Colors.green, size: 26),
                              SizedBox(width: 10),
                              Text(
                                'Order Completed & Delivered',
                                style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold, fontSize: 16),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
    );
  }
}

class _DeliveryPaymentScreen extends StatefulWidget {
  final String orderId;
  final String otp;
  final int amountPaise;
  final String? upiId;
  final String riderName;

  const _DeliveryPaymentScreen({
    required this.orderId,
    required this.otp,
    required this.amountPaise,
    required this.upiId,
    required this.riderName,
  });

  @override
  State<_DeliveryPaymentScreen> createState() => _DeliveryPaymentScreenState();
}

class _DeliveryPaymentScreenState extends State<_DeliveryPaymentScreen> {
  String? _qr;
  bool _saving = false;
  String? _error;

  String get _amount => (widget.amountPaise / 100).toStringAsFixed(2);

  void _generateQr() {
    final fields = {
      'pa': widget.upiId!,
      'pn': widget.riderName,
      'am': _amount,
      'cu': 'INR',
      'tr': widget.orderId.replaceAll('-', ''),
      'tn': 'Parindey order',
    };
    final parts = fields.entries.map((entry) =>
        '${entry.key}=${Uri.encodeComponent(entry.value)}');
    final qr = 'upi://pay?${parts.join('&')}';
    setState(() => _qr = qr);
  }

  Future<void> _completeDelivery({required bool upi}) async {
    if (_saving) return;
    final method = upi ? 'UPI' : 'cash';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm payment received'),
        content: Text('Did you receive ₹$_amount in $method?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Confirm')),
        ],
      ),
    );
    if (!mounted || confirmed != true || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await ApiService.updateOrderStatus(
      widget.orderId, 'DELIVERED', otp: widget.otp, paymentCollected: true,
    );
    if (!mounted) return;
    if (result['success'] == true) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _saving = false;
        _error = result['message']?.toString() ?? 'Could not complete delivery.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final qr = _qr;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Collect order payment')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text('₹$_amount', style: Theme.of(context).textTheme.headlineMedium),
            const Text('Amount to collect'),
            const SizedBox(height: 24),
            if (widget.upiId?.isNotEmpty == true)
              FilledButton.icon(
                onPressed: _saving || qr != null ? null : _generateQr,
                icon: const Icon(Icons.qr_code),
                label: const Text('Generate UPI QR'),
              )
            else
              const Text('UPI ID is missing. Collect cash for this order.'),
            if (qr != null) ...[
              const SizedBox(height: 12),
              Center(
                child: Semantics(
                  label: 'UPI payment QR for ₹$_amount',
                  child: QrImageView(data: qr, size: 240, backgroundColor: Colors.white),
                ),
              ),
              Center(child: SelectableText(widget.upiId!)),
              FilledButton(
                onPressed: _saving ? null : () => _completeDelivery(upi: true),
                child: const Text('Mark as Delivered'),
              ),
              const SizedBox(height: 12),
            ],
            OutlinedButton.icon(
              onPressed: _saving ? null : () => _completeDelivery(upi: false),
              icon: const Icon(Icons.payments_outlined),
              label: const Text('Cash collected · Mark as Delivered'),
            ),
            if (_saving) const LinearProgressIndicator(),
            if (_error case final error?)
              Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
      ),
    );
  }
}
