import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:parindey_patner/models/models.dart';
import 'package:parindey_patner/screens/home_screen.dart';

const _sliderKey = ValueKey('accept-order-slider');
const _dashboardKey = ValueKey('rider-dashboard');
const _openOfferKey = ValueKey('open-offer');

Future<void> _openOffer(
  WidgetTester tester, {
  required int Function() remaining,
  required Future<bool> Function(OrderModel) accept,
}) async {
  final order = OrderModel.fromJson({
    'orderId': 'offer-a',
    'restaurantName': 'Test Restaurant',
    'status': 'RIDER_ASSIGNED',
    'riderPayout': 42.5,
  });
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(splashFactory: NoSplash.splashFactory),
    home: Builder(builder: (context) {
      return Scaffold(
        key: _dashboardKey,
        body: TextButton(
          key: _openOfferKey,
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (context) => RiderOfferSheet(
              order: order,
              getRemainingSeconds: (_) => remaining(),
              onAccept: accept,
              onDecline: (_) async => false,
            ),
          ),
          child: const Text('Open offer'),
        ),
      );
    }),
  ));
  await tester.tap(find.byKey(_openOfferKey));
  await tester.pumpAndSettle();
}

Future<void> _swipe(WidgetTester tester, double fraction) async {
  final track = tester.getRect(find.byKey(_sliderKey));
  await tester.dragFrom(
    track.centerLeft + const Offset(30, 0),
    Offset((track.width - 60) * fraction, 0),
  );
  await tester.pump();
}

void main() {
  testWidgets('a swipe sends one accept and closes only the confirmed offer',
      (tester) async {
    final response = Completer<bool>();
    var remaining = 60;
    var submissions = 0;
    await _openOffer(tester, remaining: () => remaining, accept: (order) {
      expect(order.id, 'offer-a');
      submissions++;
      return response.future;
    });

    await _swipe(tester, 0.4);
    expect(submissions, 0);
    await _swipe(tester, 0.9);
    expect(submissions, 1);
    expect(find.byType(RiderOfferSheet), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    remaining = 0;
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RiderOfferSheet), findsOneWidget);
    response.complete(true);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RiderOfferSheet), findsNothing);
    expect(find.byKey(_dashboardKey), findsOneWidget);
    expect(submissions, 1);
  });

  testWidgets('a failed accept leaves the slider ready to retry', (tester) async {
    var submissions = 0;
    await _openOffer(tester, remaining: () => 60, accept: (_) async {
      submissions++;
      return submissions == 2;
    });
    await _swipe(tester, 0.9);
    await tester.pumpAndSettle();
    expect(find.byType(RiderOfferSheet), findsOneWidget);
    await _swipe(tester, 0.9);
    await tester.pumpAndSettle();
    expect(submissions, 2);
    expect(find.byKey(_dashboardKey), findsOneWidget);
  });
}
