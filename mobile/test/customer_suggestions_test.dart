import 'package:flutter_test/flutter_test.dart';
import 'package:oma_mobile/features/customers/customer_identity.dart';

void main() {
  group('buildRecentCustomerSuggestions', () {
    test('deduplicates customer names and keeps the newest record', () {
      final suggestions = buildRecentCustomerSuggestions([
        {
          'customer_name': 'Ada Okafor',
          'customer_phone': '+234 803 111 2222',
          'customer_address': '12 Market Road',
          'customer_city': 'Lagos',
          'customer_state': 'Lagos',
        },
        {
          'customer_name': 'ADA OKAFOR',
          'customer_phone': '08031112222',
          'customer_address': 'Old address',
        },
        {
          'customer_name': 'Bola Ade',
          'customer_phone': '0804-555-0000',
        },
        {
          'customer_name': 'Missing phone',
          'customer_phone': '',
        },
      ]);

      expect(suggestions, hasLength(3));
      expect(suggestions.first['customer_name'], 'Ada Okafor');
      expect(suggestions.first['customer_address'], '12 Market Road');
      expect(suggestions[1]['customer_name'], 'Bola Ade');
      expect(suggestions.last['customer_name'], 'Missing phone');
    });

    test('ignores records without a usable name but allows missing phone', () {
      final suggestions = buildRecentCustomerSuggestions([
        {'customer_name': '', 'customer_phone': '08030000000'},
        {'customer_name': 'No phone', 'customer_phone': null},
      ]);
      expect(suggestions, hasLength(1));
      expect(suggestions.single['customer_name'], 'No phone');
    });
  });
}
