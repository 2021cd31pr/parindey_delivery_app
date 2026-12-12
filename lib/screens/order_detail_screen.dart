import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qr/qr.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/notification_service.dart';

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
  bool _autoTimeoutTriggered = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialOrder != null) {
      _order = widget.initialOrder;
      _isLoading = false;
    }
    _fetchDetail();
    _startOfferCountdownTicker();
  }

  @override
  void dispose() {
    _offerCountdownTimer?.cancel();
    super.dispose();
  }

  void _startOfferCountdownTicker() {
    _offerCountdownTimer?.cancel();
    _offerCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _order == null) return;
      if (!_order!.isPendingAcceptance) return;

      setState(() {});
      if (_order!.hasTimedOffer &&
          _order!.remainingOfferSeconds <= 0 &&
          !_isUpdatingStatus &&
          !_autoTimeoutTriggered) {
        _autoTimeoutTriggered = true;
        _handleDeclineOffer(isTimeout: true);
      }
    });
  }

  Future<void> _fetchDetail() async {
    if (_order == null) {
      setState(() => _isLoading = true);
    }

    final freshOrder = await ApiService.getOrderDetails(widget.orderId);
    if (mounted) {
      setState(() {
        if (freshOrder != null) {
          _order = freshOrder;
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
    final order = _order!;
    final collectOnDelivery = const {'COD', 'CASH', 'CASH_ON_DELIVERY'}
        .contains(order.paymentMethod.toUpperCase());
    final profile = collectOnDelivery ? await ApiService.getProfile(widget.phone) : null;
    if (!mounted) return;
    if (collectOnDelivery && profile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not load payment details. Try again.')),
      );
      return;
    }
    final upiId = profile?['upiId']?.toString() ?? '';
    final amount = order.totalAmount.toStringAsFixed(2);
    final paymentUri = upiId.isEmpty || order.totalAmount <= 0 ? null : Uri(
      scheme: 'upi',
      host: 'pay',
      query: {
        'pa': upiId,
        'pn': profile?['name']?.toString() ?? 'Parindey Rider',
        'am': amount,
        'cu': 'INR',
        'tr': order.id.replaceAll('-', ''),
        'tn': 'Parindey order',
      }.entries.map((entry) =>
          '${entry.key}=${Uri.encodeComponent(entry.value)}').join('&'),
    );
    final qr = paymentUri == null ? null : QrImage(
      QrCode.fromData(data: paymentUri.toString(), errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    var paymentCollected = false;
    var enteredOtp = '';
    String? dialogError;
    bool isSubmittingOtp = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
            top: 20,
            left: 20,
            right: 20,
          ),
          child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.green[50],
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.security_rounded, color: Colors.green[700], size: 28),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Enter Delivery OTP',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          'Ask the customer for their 4-digit Delivery OTP',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              if (dialogError != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red[50],
                    border: Border.all(color: Colors.red[300]!),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, color: Colors.red, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          dialogError!,
                          style: const TextStyle(color: Colors.red, fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              if (qr != null) ...[
                Center(child: Text('Collect ₹$amount via UPI')),
                Center(child: SelectableText(upiId)),
                Center(
                  child: Semantics(
                    label: 'UPI payment QR for ₹$amount',
                    child: CustomPaint(size: const Size.square(200), painter: _UpiQrPainter(qr)),
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('I received the full order payment'),
                  value: paymentCollected,
                  onChanged: isSubmittingOtp ? null : (value) =>
                      setModalState(() => paymentCollected = value ?? false),
                ),
              ],
              TextFormField(
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 4,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 26, letterSpacing: 12, fontWeight: FontWeight.bold),
                decoration: InputDecoration(
                  hintText: '••••',
                  counterText: '',
                  prefixIcon: const Icon(Icons.pin_outlined),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.green[700]!, width: 2),
                  ),
                ),
                onChanged: (val) {
                  enteredOtp = val.trim();
                  if (dialogError != null) {
                    setModalState(() => dialogError = null);
                  } else {
                    setModalState(() {});
                  }
                },
              ),
              const SizedBox(height: 20),

              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green[700],
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: (enteredOtp.length == 4 && !isSubmittingOtp && (qr == null || paymentCollected))
                    ? () async {
                        setModalState(() {
                          isSubmittingOtp = true;
                          dialogError = null;
                        });

                        final otp = enteredOtp;
                        final res = await ApiService.updateOrderStatus(
                          widget.orderId,
                          'DELIVERED',
                          otp: otp,
                          paymentCollected: paymentCollected,
                        );

                        if (!mounted || !ctx.mounted) return;

                        if (res['success'] == true) {
                          Navigator.pop(ctx); // Close OTP modal

                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(res['message'] ?? 'Order marked as Delivered successfully!'),
                              backgroundColor: Colors.green,
                              duration: const Duration(seconds: 3),
                            ),
                          );

                          setState(() {
                            if (_order != null) {
                              _order = OrderModel(
                                id: _order!.id,
                                orderNumber: _order!.orderNumber,
                                customerName: _order!.customerName,
                                customerPhone: _order!.customerPhone,
                                customerAddress: _order!.customerAddress,
                                customerLatitude: _order!.customerLatitude,
                                customerLongitude: _order!.customerLongitude,
                                restaurantName: _order!.restaurantName,
                                restaurantPhone: _order!.restaurantPhone,
                                restaurantAddress: _order!.restaurantAddress,
                                restaurantImage: _order!.restaurantImage,
                                restaurantLatitude: _order!.restaurantLatitude,
                                restaurantLongitude: _order!.restaurantLongitude,
                                status: 'DELIVERED',
                                totalAmount: _order!.totalAmount,
                                paymentMethod: _order!.paymentMethod,
                                paymentStatus: paymentCollected ? 'PAID' : _order!.paymentStatus,
                                createdAt: _order!.createdAt,
                                assignedDeliveryAt: _order!.assignedDeliveryAt,
                                riderOfferExpiresAt: _order!.riderOfferExpiresAt,
                                items: _order!.items,
                              );
                            }
                          });

                          _fetchDetail();
                        } else {
                          setModalState(() {
                            isSubmittingOtp = false;
                            dialogError = res['message'] ?? 'Invalid delivery OTP. Please ask the customer for the correct 4-digit OTP.';
                          });
                        }
                      }
                    : null,
                child: isSubmittingOtp
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      )
                    : const Text(
                        'VERIFY OTP & COMPLETE DELIVERY',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleAcceptOffer() async {
    if (_order == null || _isUpdatingStatus) return;
    setState(() => _isUpdatingStatus = true);
    await NotificationService.resolveOffer(_order!.id);

    final res = await ApiService.acceptOrder(_order!.id, widget.phone);
    if (!mounted) return;
    setState(() => _isUpdatingStatus = false);

    if (res['success'] == true) {
      final updated = res['order'] as OrderModel?;
      setState(() {
        if (updated != null) {
          _order = updated;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Order accepted!'),
          backgroundColor: Colors.green[700],
        ),
      );
      _fetchDetail();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Could not accept delivery offer'),
          backgroundColor: Colors.red[700],
        ),
      );
      _fetchDetail();
    }
  }

  Future<void> _handleDeclineOffer({bool isTimeout = false}) async {
    if (_order == null || _isUpdatingStatus) return;
    setState(() => _isUpdatingStatus = true);
    await NotificationService.resolveOffer(_order!.id);

    final res = await ApiService.declineOrder(
      _order!.id,
      widget.phone,
      reason: isTimeout ? 'TIMEOUT_30S' : 'DECLINED',
    );
    if (!mounted) return;
    setState(() => _isUpdatingStatus = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isTimeout
              ? '30s timer expired - offer declined and returned to Admin.'
              : (res['message']?.toString() ?? 'Order declined.'),
        ),
        backgroundColor: isTimeout ? Colors.orange[800] : Colors.grey[800],
      ),
    );
    if (Navigator.canPop(context)) {
      Navigator.pop(context, true);
    }
  }
  Future<void> _performStatusUpdate(String newStatus) async {
    setState(() => _isUpdatingStatus = true);

    final res = await ApiService.updateOrderStatus(widget.orderId, newStatus);

    if (!mounted) return;

    setState(() => _isUpdatingStatus = false);

    if (res['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message'] ?? 'Order status updated to ${newStatus.replaceAll("_", " ")}'),
          backgroundColor: Colors.green,
          duration: const Duration(seconds: 3),
        ),
      );

      setState(() {
        if (_order != null) {
          _order = OrderModel(
            id: _order!.id,
            orderNumber: _order!.orderNumber,
            customerName: _order!.customerName,
            customerPhone: _order!.customerPhone,
            customerAddress: _order!.customerAddress,
            customerLatitude: _order!.customerLatitude,
            customerLongitude: _order!.customerLongitude,
            restaurantName: _order!.restaurantName,
            restaurantPhone: _order!.restaurantPhone,
            restaurantAddress: _order!.restaurantAddress,
            restaurantImage: _order!.restaurantImage,
            restaurantLatitude: _order!.restaurantLatitude,
            restaurantLongitude: _order!.restaurantLongitude,
            status: newStatus,
            totalAmount: _order!.totalAmount,
            paymentMethod: _order!.paymentMethod,
            paymentStatus: _order!.paymentStatus,
            createdAt: _order!.createdAt,
            assignedDeliveryAt: _order!.assignedDeliveryAt,
            riderOfferExpiresAt: _order!.riderOfferExpiresAt,
            items: _order!.items,
          );
        }
      });

      _fetchDetail();
    } else {
      final errorMsg = res['message'] ?? 'Failed to update order status';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errorMsg),
          backgroundColor: Colors.red[700],
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toUpperCase()) {
      case 'RIDER_ASSIGNED':
        return Colors.red[700]!;
      case 'OUT_FOR_PICKUP':
      case 'REACHED_RESTAURANT':
        return Colors.indigo[700]!;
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
            onPressed: _fetchDetail,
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
                        onPressed: _fetchDetail,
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
                                  // Call Shop Button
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
                                  // Navigate to Shop Button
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
                                  // Call Customer Button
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
                                  // Drop Route Navigation Button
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
                      // Urgent 30-Second Offer Banner & Actions when RIDER_ASSIGNED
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
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.timer, color: Colors.red[700], size: 22),
                                  const SizedBox(width: 8),
                                  Text(
                                    'ACCEPT WITHIN ${_order!.remainingOfferSeconds}s',
                                    style: TextStyle(
                                      color: Colors.red[900],
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'If not accepted within 30 seconds, this order is automatically marked as declined and reassigned.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.red[800], fontSize: 12),
                              ),
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.red[700],
                                        side: BorderSide(color: Colors.red[400]!),
                                        padding: const EdgeInsets.symmetric(vertical: 14),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                      ),
                                      onPressed: _isUpdatingStatus ? null : () => _handleDeclineOffer(),
                                      icon: const Icon(Icons.close),
                                      label: const Text('Decline', style: TextStyle(fontWeight: FontWeight.bold)),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    flex: 2,
                                    child: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.green[700],
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(vertical: 14),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                      ),
                                      onPressed: _isUpdatingStatus ? null : _handleAcceptOffer,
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
                      ] else if (!isDelivered && _order!.status.toUpperCase() != 'CANCELLED') ...[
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

                        // Prominent "Mark as Delivered" Button (requires Customer 4-digit Delivery OTP)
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

class _UpiQrPainter extends CustomPainter {
  final QrImage qr;

  _UpiQrPainter(this.qr);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final module = (size.width / (qr.moduleCount + 8)).floorToDouble();
    final offset = ((size.width - qr.moduleCount * module) / 2).floorToDouble();
    final dark = Paint()..color = Colors.black;
    for (var row = 0; row < qr.moduleCount; row++) {
      for (var column = 0; column < qr.moduleCount; column++) {
        if (qr.isDark(row, column)) {
          canvas.drawRect(Rect.fromLTWH(offset + column * module,
              offset + row * module, module, module), dark);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_UpiQrPainter oldDelegate) => oldDelegate.qr != qr;
}
