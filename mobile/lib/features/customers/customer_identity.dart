/// Shared customer identity helpers used by sales entry and the customer
/// directory. Nigerian numbers are canonicalized to their local 0-prefixed
/// form so +234 and 0-prefixed versions identify the same contact.
String normalizeCustomerPhone(String value) {
  var digits = value.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.startsWith('234') && digits.length == 13) {
    digits = '0${digits.substring(3)}';
  } else if (digits.length == 10 && !digits.startsWith('0')) {
    digits = '0$digits';
  }
  return digits;
}

/// Reuses the newest sale contact for each normalized customer name.
/// Phone is not required: staff can still select a previous named customer
/// whose contact details were incomplete and fill or correct them on this sale.
List<Map<String, dynamic>> buildRecentCustomerSuggestions(List<dynamic> sales) {
  final seen = <String>{};
  final suggestions = <Map<String, dynamic>>[];
  for (final raw in sales) {
    if (raw is! Map) continue;
    final sale = Map<String, dynamic>.from(raw);
    final customerName = (sale['customer_name'] ?? '').toString().trim();
    final nameKey = customerName.toLowerCase().replaceAll(RegExp(r'\\s+'), ' ');
    if (customerName.isEmpty || !seen.add(nameKey)) continue;
    final phoneNumber = (sale['customer_phone'] ?? '').toString().trim();
    suggestions.add({
      'customer_name': customerName,
      'customer_phone': phoneNumber,
      'customer_address': sale['customer_address'] ?? '',
      'customer_city': sale['customer_city'] ?? '',
      'customer_state': sale['customer_state'] ?? '',
    });
    if (suggestions.length >= 100) break;
  }
  return suggestions;
}
