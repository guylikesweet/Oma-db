/// Pure, offline-only landed-cost calculations. This file deliberately has
/// no API, database, authentication, connectivity, or platform dependencies.
class ShipmentParcelInput {
  const ShipmentParcelInput({
    required this.name,
    required this.unitPriceRmb,
    required this.productWeightKg,
    required this.quantity,
    this.repackingCostNaira = 0,
    this.courierCostNaira = 0,
  });

  final String name;
  final double unitPriceRmb;
  final double productWeightKg;
  final int quantity;
  final double repackingCostNaira;
  final double courierCostNaira;
}

class ShipmentParcelCost {
  const ShipmentParcelCost({
    required this.name,
    required this.quantity,
    required this.supplierUnitCostNaira,
    required this.shippingCostNaira,
    required this.repackingCostNaira,
    required this.courierCostNaira,
    required this.packagingWeightShareKg,
    required this.chargeableWeightKg,
    required this.totalNaira,
  });

  final String name;
  final int quantity;
  final double supplierUnitCostNaira;
  final double shippingCostNaira;
  final double repackingCostNaira;
  final double courierCostNaira;
  final double packagingWeightShareKg;
  final double chargeableWeightKg;
  final double totalNaira;

  double get perUnitTotalNaira => quantity > 0 ? totalNaira / quantity : 0;
}

class ShipmentCostResult {
  const ShipmentCostResult({
    required this.transactionRate,
    required this.shippingRatePerKg,
    required this.totalBilledWeightKg,
    required this.totalPackagingWeightKg,
    required this.parcels,
    required this.totalSupplierNaira,
    required this.totalShippingNaira,
    required this.totalRepackingNaira,
    required this.totalCourierNaira,
    required this.grandTotalNaira,
  });

  final double transactionRate;
  final double shippingRatePerKg;
  final double totalBilledWeightKg;
  final double totalPackagingWeightKg;
  final List<ShipmentParcelCost> parcels;
  final double totalSupplierNaira;
  final double totalShippingNaira;
  final double totalRepackingNaira;
  final double totalCourierNaira;
  final double grandTotalNaira;
}

/// Calculates the transaction FX rate as Naira debited / total RMB paid.
/// Outer-carton weight is shared equally across parcel lines, then each
/// parcel's carton-inclusive weight is proportionally adjusted to the carrier's
/// billed weight, ensuring all of the carrier bill is allocated across parcels.
/// Per-parcel costs are divided by the number of units in that parcel.
ShipmentCostResult calculateShipmentCosts({
  required double nairaDebited,
  required double totalRmbPaid,
  required double shippingBillNaira,
  required double outerBoxWeightKg,
  required List<ShipmentParcelInput> parcels,
  double? carrierBilledWeightKg,
}) {
  final numericInputs = <double>[
    nairaDebited,
    totalRmbPaid,
    shippingBillNaira,
    outerBoxWeightKg,
    if (carrierBilledWeightKg != null) carrierBilledWeightKg,
    for (final parcel in parcels) ...[
      parcel.unitPriceRmb,
      parcel.productWeightKg,
      parcel.repackingCostNaira,
      parcel.courierCostNaira,
    ],
  ];
  if (numericInputs.any((value) => !value.isFinite)) {
    throw ArgumentError('All prices, costs and weights must be finite numbers.');
  }

  if (nairaDebited < 0 || totalRmbPaid < 0 ||
      ((nairaDebited == 0) != (totalRmbPaid == 0))) {
    throw ArgumentError('Enter both transaction amounts, or leave both blank when calculating non-supplier costs.');
  }
  if (shippingBillNaira < 0 || outerBoxWeightKg < 0) {
    throw ArgumentError('Shipping bill and box weight cannot be negative.');
  }
  if (parcels.isEmpty) {
    throw ArgumentError('Add at least one parcel/product line.');
  }
  for (final parcel in parcels) {
    if (parcel.name.trim().isEmpty ||
        parcel.unitPriceRmb < 0 ||
        parcel.productWeightKg < 0 ||
        parcel.quantity <= 0 ||
        parcel.repackingCostNaira < 0 ||
        parcel.courierCostNaira < 0) {
      throw ArgumentError('Check each parcel name, price, weight, quantity and extra costs.');
    }
  }

  final productWeight = parcels.fold<double>(
    0, (sum, parcel) => sum + parcel.productWeightKg,
  );
  final calculatedBilledWeight = productWeight + outerBoxWeightKg;
  final billedWeight = carrierBilledWeightKg ?? calculatedBilledWeight;
  if ((shippingBillNaira > 0 &&
          (calculatedBilledWeight <= 0 || billedWeight <= 0)) ||
      (carrierBilledWeightKg != null && carrierBilledWeightKg <= 0) ||
      billedWeight + 0.000001 < calculatedBilledWeight) {
    throw ArgumentError(
      'Carrier billed weight cannot be less than the entered product and outer-box weight.',
    );
  }

  final transactionRate = totalRmbPaid == 0 ? 0.0 : nairaDebited / totalRmbPaid;
  if (transactionRate == 0 && parcels.any((parcel) => parcel.unitPriceRmb > 0)) {
    throw ArgumentError('Enter the transaction exchange amounts to calculate supplier costs.');
  }
  final shippingRate = billedWeight == 0 ? 0.0 : shippingBillNaira / billedWeight;
  final boxShare = outerBoxWeightKg / parcels.length;
  final chargeableWeightScale = calculatedBilledWeight == 0
      ? 0.0
      : billedWeight / calculatedBilledWeight;

  var supplierTotal = 0.0;
  var shippingTotal = 0.0;
  var repackingTotal = 0.0;
  var courierTotal = 0.0;

  final results = parcels.map((parcel) {
    final supplier = parcel.unitPriceRmb * transactionRate * parcel.quantity;
    final allocatedWeight = parcel.productWeightKg + boxShare;
    final chargeableWeight = allocatedWeight * chargeableWeightScale;
    final shipping = chargeableWeight * shippingRate;
    final extras = parcel.repackingCostNaira + parcel.courierCostNaira;
    supplierTotal += supplier;
    shippingTotal += shipping;
    repackingTotal += parcel.repackingCostNaira;
    courierTotal += parcel.courierCostNaira;
    return ShipmentParcelCost(
      name: parcel.name.trim(),
      quantity: parcel.quantity,
      supplierUnitCostNaira: parcel.unitPriceRmb * transactionRate,
      shippingCostNaira: shipping,
      repackingCostNaira: parcel.repackingCostNaira,
      courierCostNaira: parcel.courierCostNaira,
      packagingWeightShareKg: boxShare,
      chargeableWeightKg: chargeableWeight,
      totalNaira: supplier + shipping + extras,
    );
  }).toList(growable: false);

  return ShipmentCostResult(
    transactionRate: transactionRate,
    shippingRatePerKg: shippingRate,
    totalBilledWeightKg: billedWeight,
    totalPackagingWeightKg: outerBoxWeightKg,
    parcels: results,
    totalSupplierNaira: supplierTotal,
    totalShippingNaira: shippingTotal,
    totalRepackingNaira: repackingTotal,
    totalCourierNaira: courierTotal,
    grandTotalNaira: supplierTotal + shippingTotal + repackingTotal + courierTotal,
  );
}
