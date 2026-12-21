/// Pure offline calculation functions for product pricing and parcel freight.

class ProductOrderPrice {
  const ProductOrderPrice({required this.transactionRate,required this.orderTotalNaira,required this.unitPriceYuan,required this.unitPriceNaira});
  final double transactionRate,orderTotalNaira,unitPriceYuan,unitPriceNaira;
}
ProductOrderPrice calculateProductOrderPrice({required double nairaDebited,required double totalYuanPaid,required double orderPriceYuan,required int units}) {
  final values=[nairaDebited,totalYuanPaid,orderPriceYuan];
  if(values.any((v)=>!v.isFinite))throw ArgumentError('Amounts must be finite numbers.');
  if(nairaDebited<=0||totalYuanPaid<=0||orderPriceYuan<0||units<=0)throw ArgumentError('Enter positive transaction amounts, a non-negative order price and at least one unit.');
  final rate=nairaDebited/totalYuanPaid, total=orderPriceYuan*rate;
  return ProductOrderPrice(transactionRate:rate,orderTotalNaira:total,unitPriceYuan:orderPriceYuan/units,unitPriceNaira:total/units);
}

class ParcelShippingCost {
  const ParcelShippingCost({required this.shippingRatePerKg,required this.cartonWeightShareKg,required this.chargeableWeightKg,required this.shippingCostNaira,this.shippingCostPerUnitNaira});
  final double shippingRatePerKg,cartonWeightShareKg,chargeableWeightKg,shippingCostNaira;
  final double? shippingCostPerUnitNaira;
}
ParcelShippingCost calculateParcelShippingCost({required double totalShippingBillNaira,required double totalShipmentWeightKg,required double outerCartonWeightKg,required int parcelCountInCarton,required double parcelActualWeightKg,int? unitsInParcel}) {
  final values=[totalShippingBillNaira,totalShipmentWeightKg,outerCartonWeightKg,parcelActualWeightKg];
  if(values.any((v)=>!v.isFinite))throw ArgumentError('Amounts and weights must be finite numbers.');
  if(totalShippingBillNaira<0||totalShipmentWeightKg<=0||outerCartonWeightKg<0||parcelActualWeightKg<0||parcelCountInCarton<=0||(unitsInParcel!=null&&unitsInParcel<=0))throw ArgumentError('Check the shipment bill, weights, parcel count and optional unit count.');
  if(outerCartonWeightKg>totalShipmentWeightKg)throw ArgumentError('Outer carton weight cannot exceed total shipment weight.');
  final rate=totalShippingBillNaira/totalShipmentWeightKg;
  final share=outerCartonWeightKg/parcelCountInCarton;
  final chargeable=parcelActualWeightKg+share;
  final cost=chargeable*rate;
  return ParcelShippingCost(shippingRatePerKg:rate,cartonWeightShareKg:share,chargeableWeightKg:chargeable,shippingCostNaira:cost,shippingCostPerUnitNaira:unitsInParcel==null?null:cost/unitsInParcel);
}
