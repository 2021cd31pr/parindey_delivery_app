import 'package:flutter_test/flutter_test.dart';
import 'package:parindey_patner/models/models.dart';

void main() {
  test('offer countdown and amount use server values', () {
    final server = DateTime.utc(2026, 12, 13, 2);
    final order = OrderModel.fromJson({
      'id': 'offer-a',
      'status': 'RIDER_ASSIGNED',
      'createdAt': '2026-12-12T22:00:00Z',
      'riderOfferExpiresAt': server.add(const Duration(seconds: 60)).toIso8601String(),
      'serverTimeEpochMs': server.millisecondsSinceEpoch,
      'riderPayout': 42.5,
      'deliveryFee': 90,
      'pickupDistanceKm': 2.6,
    });

    expect(order.remainingOfferSeconds, inInclusiveRange(59, 60));
    expect(order.riderPay, 42.5);
    expect(order.pickupDistanceKm, 2.6);
  });

  test('a missing deadline or rider payout does not use a guessed value', () {
    final order = OrderModel.fromJson({
      'id': 'offer-b',
      'status': 'RIDER_ASSIGNED',
      'totalAmount': 500,
      'deliveryFee': 90,
    });

    expect(order.remainingOfferSeconds, 0);
    expect(order.riderPay, isNull);
  });
}
