import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

      if (_order!.remainingOfferSeconds <= 1) {
        timer.cancel();
        if (!_autoTimeoutTriggered && _order!.isPendingAcceptance) {
          _autoTimeoutTriggered = true;
          _handleAutoRejectOffer();
        }
      } else {
        setState(() {});
      }
    });
  }

  Future<void> _handleAutoRejectOffer() async {
    if (!mounted || _order == null) return;
    await NotificationService.triggerAlarmSound();

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Order acceptance offer expired (30s timeout). Order returned to pool.'),
        backgroundColor: Colors.red,
        duration: Duration(seconds: 4),
      ),
    );

    _performStatusUpdate('REJECTED');
  }

  Future<void> _fetchDetail({bool silent = false, bool force = false}) async {
    final now = DateTime.now();
    if (!force && _lastFetchTime != null && now.difference(_lastFetchTime!).inSeconds < 8) {
      return;
    }
    _lastFetchTime = now;

    if (_order == null && !silent) {
      setState(() => _isLoading = true);
    }

    final freshOrder = await ApiService.getOrderDetails(widget.orderId);
    if (mounted && freshOrder != null) {
      final hasChanged = _order == null ||
          _order!.status != freshOrder.status ||
          _order!.paymentStatus != freshOrder.paymentStatus;

      if (hasChanged || _isLoading) {
        setState(() {
          _order = freshOrder;
          if (_order!.isPendingAcceptance && (_offerCountdownTimer == null || !_offerCountdownTimer!.isActive)) {
            _startOfferTimer();
          }
          _isLoading = false;
        });
      }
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

  void _showPaymentQrDialog() async {
    if (_order == null) return;

    final prefs = await SharedPreferences.getInstance();
    String defaultUpi = prefs.getString('custom_merchant_upi') ??
        (_order!.restaurantUpiId.isNotEmpty ? _order!.restaurantUpiId : '');

    final upiController = TextEditingController(text: defaultUpi);

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final String currentUpi = upiController.text.trim();
          final String cleanName = Uri.encodeComponent(_order!.restaurantName.isNotEmpty ? _order!.restaurantName : 'Parindey Delivery');
          final String cleanNote = Uri.encodeComponent('Order ${_order!.orderNumber}');
          final String amountStr = _order!.totalAmount.toStringAsFixed(2);

          final String upiUri = currentUpi.isNotEmpty
              ? 'upi://pay?pa=$currentUpi&pn=$cleanName&am=$amountStr&tn=$cleanNote&cu=INR'
              : 'https://parindey-production.up.railway.app/api/v1/payments/razorpay/doorstep/${_order!.id}';

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey[300],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 16),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.qr_code_2_rounded, color: Color(0xFF1A365D), size: 28),
                    SizedBox(width: 8),
                    Text(
                      'Doorstep Payment QR Code',
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Scan with Google Pay, PhonePe, Paytm, or BHIM',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey[600], fontSize: 13),
                ),
                const SizedBox(height: 16),

                if (currentUpi.isNotEmpty)
                  TextFormField(
                    controller: upiController,
                    decoration: InputDecoration(
                      labelText: 'Payee Merchant UPI ID (VPA)',
                      hintText: 'e.g. merchant@okicici',
                      prefixIcon: const Icon(Icons.account_balance_wallet),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    onChanged: (val) async {
                      setModalState(() {});
                      await prefs.setString('custom_merchant_upi', val.trim());
                    },
                  ),
                if (currentUpi.isNotEmpty) const SizedBox(height: 16),

                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.grey[300]!),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black12,
                        blurRadius: 10,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: QrImageView(
                    data: upiUri,
                    version: QrVersions.auto,
                    size: 200.0,
                    backgroundColor: Colors.white,
                    errorStateBuilder: (c, e) => const Text('Could not generate QR Code'),
                  ),
                ),
                const SizedBox(height: 16),

                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF9F2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Amount to Collect:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                      Text(
                        '₹${_order!.totalAmount.toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF1A365D)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1A365D),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close QR Code', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _promptMarkAsDelivered() {
    if (_order == null) return;

    final isPrepaid = _order!.paymentStatus.toUpperCase() == 'PAID' ||
        _order!.paymentMethod.toUpperCase() == 'ONLINE' ||
        _order!.paymentMethod.toUpperCase() == 'PREPAID';

    String selectedPaymentMethod = isPrepaid ? 'PREPAID' : 'CASH';
    final otpController = TextEditingController();
    String? dialogError;
    bool isSubmitting = false;
    bool qrIssued = false;
    String? qrImageUrl;
    int? amountPaise;
    String paymentStatus = 'PENDING';
    Timer? pollTimer;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF9F2),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.security_rounded, color: Color(0xFF1A365D), size: 28),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isPrepaid ? 'Prepaid Delivery Verification' : 'Doorstep Payment & OTP',
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            isPrepaid ? 'Ask customer for 4-digit Delivery OTP' : 'Select payment mode & enter customer 4-digit OTP',
                            style: const TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                if (dialogError != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red[50],
                      border: Border.all(color: Colors.red[300]!),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      dialogError!,
                      style: const TextStyle(color: Colors.red, fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // Payment Method Selector for Unpaid COD orders
                if (!isPrepaid && !qrIssued) ...[
                  const Text('Select Payment Method:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.payments, size: 18),
                              SizedBox(width: 6),
                              Text('Cash Collection'),
                            ],
                          ),
                          selected: selectedPaymentMethod == 'CASH',
                          onSelected: (sel) {
                            if (sel && !qrIssued) {
                              setModalState(() => selectedPaymentMethod = 'CASH');
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ChoiceChip(
                          label: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.qr_code, size: 18),
                              SizedBox(width: 6),
                              Text('Razorpay UPI'),
                            ],
                          ),
                          selected: selectedPaymentMethod == 'RAZORPAY_UPI',
                          onSelected: (sel) {
                            if (sel) {
                              setModalState(() => selectedPaymentMethod = 'RAZORPAY_UPI');
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],

                // Customer 4-digit OTP Field
                TextFormField(
                  controller: otpController,
                  autofocus: !qrIssued,
                  enabled: !qrIssued || paymentStatus == 'PAID',
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 26, letterSpacing: 12, fontWeight: FontWeight.bold),
                  decoration: InputDecoration(
                    labelText: 'Customer 4-digit Delivery OTP',
                    hintText: '••••',
                    counterText: '',
                    prefixIcon: const Icon(Icons.pin_outlined),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onChanged: (val) {
                    if (dialogError != null) setModalState(() => dialogError = null);
                  },
                ),
                const SizedBox(height: 16),

                // Issued Doorstep Razorpay QR Display
                if (qrIssued) ...[
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFF1A365D)!, width: 1.5),
                    ),
                    child: Column(
                      children: [
                        if (qrImageUrl != null && qrImageUrl!.isNotEmpty)
                          Image.network(
                            qrImageUrl!,
                            height: 180,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Icon(Icons.qr_code_2, size: 140, color: const Color(0xFF1A365D)),
                          )
                        else
                          QrImageView(
                            data: 'https://parindey-production.up.railway.app/api/v1/payments/razorpay/doorstep/${_order!.id}',
                            size: 160,
                          ),
                        const SizedBox(height: 10),
                        Text(
                          'Amount to Pay: ₹${((amountPaise ?? (_order!.totalAmount * 100).toInt()) / 100.0).toStringAsFixed(2)}',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1A365D)),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              paymentStatus == 'PAID' ? Icons.check_circle : Icons.sync,
                              color: paymentStatus == 'PAID' ? const Color(0xFF1A365D) : Colors.amber,
                              size: 18,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              paymentStatus == 'PAID'
                                  ? 'Payment Received via Razorpay! 🎉'
                                  : 'Waiting for Customer UPI Payment...',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: paymentStatus == 'PAID' ? const Color(0xFF1A365D) : Colors.amber[800],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // Action Button Logic
                if (selectedPaymentMethod == 'RAZORPAY_UPI' && !qrIssued) ...[
                  // Issue Doorstep Razorpay QR Button
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1A365D),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: (otpController.text.trim().length == 4 && !isSubmitting)
                        ? () async {
                            setModalState(() {
                              isSubmitting = true;
                              dialogError = null;
                            });

                            final otp = otpController.text.trim();
                            final res = await ApiService.createDoorstepRazorpayQr(_order!.id, otp: otp);

                            if (!mounted) return;

                            if (res['success'] == true) {
                              setModalState(() {
                                isSubmitting = false;
                                qrIssued = true;
                                qrImageUrl = res['qrImageUrl']?.toString() ?? res['qrCodeUrl']?.toString();
                                amountPaise = (res['amountPaise'] as num?)?.toInt();
                                paymentStatus = res['paymentStatus']?.toString().toUpperCase() ?? 'PENDING';
                              });

                              // Start 4-second polling loop for Razorpay Doorstep payment verification
                              pollTimer?.cancel();
                              pollTimer = Timer.periodic(const Duration(seconds: 4), (_) async {
                                final refRes = await ApiService.refreshDoorstepRazorpayQr(_order!.id);
                                if (mounted && refRes['success'] == true) {
                                  final status = refRes['paymentStatus']?.toString().toUpperCase() ??
                                      refRes['status']?.toString().toUpperCase() ??
                                      'PENDING';
                                  setModalState(() {
                                    paymentStatus = status;
                                  });
                                  if (status == 'PAID' || status == 'COMPLETED' || status == 'SUCCESS') {
                                    pollTimer?.cancel();
                                  }
                                }
                              });
                            } else {
                              setModalState(() {
                                isSubmitting = false;
                                dialogError = res['message'] ?? 'Could not generate Razorpay UPI QR.';
                              });
                            }
                          }
                        : null,
                    icon: const Icon(Icons.qr_code),
                    label: isSubmitting
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Text('GENERATE RAZORPAY UPI QR', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  ),
                ] else ...[
                  // Mark Delivered Button
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1A365D),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: (otpController.text.trim().length == 4 &&
                            !isSubmitting &&
                            (!qrIssued || paymentStatus == 'PAID'))
                        ? () async {
                            setModalState(() {
                              isSubmitting = true;
                              dialogError = null;
                            });

                            final otp = otpController.text.trim();
                            // Cash collection sets paymentCollected: true. Razorpay QR & Prepaid omit paymentCollected!
                            final bool? isCashCollected = selectedPaymentMethod == 'CASH' ? true : null;

                            final res = await ApiService.updateOrderStatus(
                              _order!.id,
                              'DELIVERED',
                              otp: otp,
                              paymentCollected: isCashCollected,
                            );

                            if (!mounted) return;

                            if (res['success'] == true) {
                              pollTimer?.cancel();
                              Navigator.pop(ctx);

                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(res['message'] ?? 'Order marked as Delivered successfully!'),
                                  backgroundColor: const Color(0xFF1A365D),
                                  duration: const Duration(seconds: 3),
                                ),
                              );

                              _fetchDetail(silent: true, force: true);
                            } else {
                              setModalState(() {
                                isSubmitting = false;
                                dialogError = res['message'] ?? 'Invalid delivery OTP or failed to complete order.';
                              });
                            }
                          }
                        : null,
                    child: isSubmitting
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : Text(
                            qrIssued && paymentStatus != 'PAID'
                                ? 'WAITING FOR RAZORPAY PAYMENT...'
                                : 'CONFIRM & MARK DELIVERED',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                          ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    ).whenComplete(() {
      pollTimer?.cancel();
    });
  }

  void _promptRestaurantHandover() {
    if (_order == null) return;
    final otpController = TextEditingController();
    String? dialogError;
    bool isSubmitting = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFFFF9F2),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              top: 16,
              left: 20,
              right: 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Restaurant Handover OTP',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1A365D)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Ask the restaurant for the 4-digit handover OTP to confirm order pickup.',
                  style: TextStyle(fontSize: 13, color: Color(0xFF0B192C)),
                ),
                const SizedBox(height: 16),
                
                if (dialogError != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red[50],
                      border: Border.all(color: Colors.red[300]!),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      dialogError!,
                      style: const TextStyle(color: Colors.red, fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                TextFormField(
                  controller: otpController,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 26, letterSpacing: 12, fontWeight: FontWeight.bold),
                  decoration: InputDecoration(
                    hintText: '••••',
                    counterText: '',
                    prefixIcon: const Icon(Icons.storefront, color: Color(0xFF1A365D)),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onChanged: (val) {
                    if (dialogError != null) setModalState(() => dialogError = null);
                  },
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1A365D),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: (otpController.text.trim().length == 4 && !isSubmitting)
                      ? () async {
                          setModalState(() {
                            isSubmitting = true;
                            dialogError = null;
                          });

                          final otp = otpController.text.trim();
                          final res = await ApiService.verifyRestaurantHandoverOtp(_order!.id, otp);

                          if (!mounted) return;

                          if (res['success'] == true) {
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(res['message'] ?? 'Order picked up successfully! Route to customer.'),
                                backgroundColor: const Color(0xFF1A365D),
                                duration: const Duration(seconds: 3),
                              ),
                            );
                            _fetchDetail(silent: true, force: true);
                          } else {
                            setModalState(() {
                              isSubmitting = false;
                              dialogError = res['message'] ?? 'Invalid restaurant handover OTP';
                            });
                          }
                        }
                      : null,
                  child: isSubmitting
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Text(
                          'CONFIRM PICKUP',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _performStatusUpdate(String newStatus) async {
    setState(() => _isUpdatingStatus = true);

    final res = await ApiService.updateOrderStatus(widget.orderId, newStatus);

    if (!mounted) return;

    setState(() => _isUpdatingStatus = false);

    if (res['success'] == true) {
      _offerCountdownTimer?.cancel();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message'] ?? 'Order status updated to ${newStatus.replaceAll("_", " ")}'),
          backgroundColor: const Color(0xFF1A365D),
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
            restaurantLatitude: _order!.restaurantLatitude,
            restaurantLongitude: _order!.restaurantLongitude,
            status: newStatus,
            totalAmount: _order!.totalAmount,
            paymentMethod: _order!.paymentMethod,
            paymentStatus: _order!.paymentStatus,
            createdAt: _order!.createdAt,
            items: _order!.items,
            remainingOfferSeconds: 0,
            isPendingAcceptance: false,
          );
        }
      });

      _fetchDetail(silent: true, force: true);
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
      case 'OUT_FOR_DELIVERY':
        return const Color(0xFF1A365D)!;
      case 'DELIVERED':
      case 'COMPLETED':
        return const Color(0xFF1A365D)!;
      case 'ASSIGNED':
      case 'ACCEPTED':
        return Colors.blue[700]!;
      case 'CANCELLED':
      case 'REJECTED':
        return Colors.red[700]!;
      default:
        return const Color(0xFF1A365D);
    }
  }

  @override
  Widget build(BuildContext context) {
    const primaryColor = Color(0xFF1A365D);

    final isDelivered = _order != null &&
        (_order!.status.toUpperCase() == 'DELIVERED' || _order!.status.toUpperCase() == 'COMPLETED');

    return Scaffold(
      backgroundColor: const Color(0xFFFFF9F2),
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
                          color: _getStatusColor(_order!.status).withValues(alpha: 0.1),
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
                                      color: const Color(0xFFFFF9F2),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.storefront, color: primaryColor),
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
                                        foregroundColor: primaryColor,
                                        side: const BorderSide(color: primaryColor),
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
                                        backgroundColor: primaryColor,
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
                              const SizedBox(height: 14),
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
                                        backgroundColor: const Color(0xFF1A365D),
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
                              backgroundColor: const Color(0xFF1A365D),
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: _isUpdatingStatus ? null : _promptRestaurantHandover,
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
                            backgroundColor: const Color(0xFF1A365D),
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
                            color: const Color(0xFFFFF9F2),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFF1A365D)!),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.task_alt, color: const Color(0xFF1A365D), size: 26),
                              SizedBox(width: 10),
                              Text(
                                'Order Completed & Delivered',
                                style: TextStyle(color: const Color(0xFF1A365D), fontWeight: FontWeight.bold, fontSize: 16),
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
