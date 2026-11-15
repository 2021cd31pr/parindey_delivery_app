import 'package:flutter_test/flutter_test.dart';
import 'package:parindey_patner/main.dart';

void main() {
  testWidgets('App load test', (WidgetTester tester) async {
    await tester.pumpWidget(const ParindeyPartnerApp(isLoggedIn: false, phone: ''));
    expect(find.text('Parindey Partner'), findsWidgets);
  });
}
