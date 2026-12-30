import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oma_mobile/features/shipping/shipping_cost_calculator_page.dart';

void main() {
  testWidgets('product import cost applies fixed packing once and clearing per kg', (tester) async {
    await tester.view.setPhysicalSize(const Size(1080, 2400));
    await tester.view.setDevicePixelRatio(1);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: ShippingCostCalculatorPage()));

    final fields = find.byType(TextField);
    final inputs = <int, String>{
      4: '10', // USD per kg
      5: '5', // one fixed USD packing fee
      6: '2000', // clearing NGN per kg
      7: '1500', // NGN per USD
      8: '2', // product weight in kg
    };
    for (final entry in inputs.entries) {
      final field = fields.at(entry.key);
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, entry.value);
    }

    final calculate = find.text('Calculate product import cost');
    await tester.ensureVisible(calculate);
    await tester.pumpAndSettle();
    await tester.tap(calculate);
    await tester.pumpAndSettle();

    // ((10 USD/kg * 2 kg) + 5 USD fixed packing) * 1,500 + (2,000 * 2)
    // = 41,500 NGN. A per-kg packing mistake would produce a different total.
    expect(find.text('₦41,500.00'), findsOneWidget);
    expect(find.text('₦7,500.00'), findsOneWidget);
    expect(find.text('₦4,000.00'), findsOneWidget);
  });
}