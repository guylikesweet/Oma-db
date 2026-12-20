String salesManagementMoney(dynamic value) {
  if (value == null) return '₦0.00';
  final number = value is num ? value : num.tryParse('$value') ?? 0;
  return '₦${number.toStringAsFixed(2)}';
}
