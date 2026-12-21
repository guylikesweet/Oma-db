import 'package:flutter_test/flutter_test.dart';
import 'package:oma_mobile/features/shipping/shipment_cost_calculator.dart';

void main() {
  group('offline product pricing', () {
    test('derives joint transaction rate and order/unit prices', () {
      final r=calculateProductOrderPrice(nairaDebited:150000,totalYuanPaid:10000,orderPriceYuan:240,units:12);
      expect(r.transactionRate,15); expect(r.orderTotalNaira,3600);
      expect(r.unitPriceYuan,20); expect(r.unitPriceNaira,300);
    });
    test('rejects invalid transaction inputs and unit count', () {
      expect(()=>calculateProductOrderPrice(nairaDebited:double.infinity,totalYuanPaid:10,orderPriceYuan:20,units:1),throwsArgumentError);
      expect(()=>calculateProductOrderPrice(nairaDebited:100,totalYuanPaid:10,orderPriceYuan:20,units:0),throwsArgumentError);
    });
  });
  group('offline parcel freight allocation', () {
    test('shares carton weight and calculates parcel and per-unit freight', () {
      final r=calculateParcelShippingCost(totalShippingBillNaira:10000,totalShipmentWeightKg:20,outerCartonWeightKg:1,parcelCountInCarton:5,parcelActualWeightKg:2.5,unitsInParcel:10);
      expect(r.shippingRatePerKg,500); expect(r.cartonWeightShareKg,0.2);
      expect(r.chargeableWeightKg,2.7); expect(r.shippingCostNaira,1350);
      expect(r.shippingCostPerUnitNaira,135);
    });
    test('unit count is optional', () {
      final r=calculateParcelShippingCost(totalShippingBillNaira:6000,totalShipmentWeightKg:12,outerCartonWeightKg:0.5,parcelCountInCarton:5,parcelActualWeightKg:1);
      expect(r.cartonWeightShareKg,0.1); expect(r.chargeableWeightKg,1.1);
      expect(r.shippingCostNaira,closeTo(550,0.001)); expect(r.shippingCostPerUnitNaira,isNull);
    });
    test('rejects invalid weights and parcel count', () {
      expect(()=>calculateParcelShippingCost(totalShippingBillNaira:1000,totalShipmentWeightKg:0,outerCartonWeightKg:0.5,parcelCountInCarton:5,parcelActualWeightKg:1),throwsArgumentError);
      expect(()=>calculateParcelShippingCost(totalShippingBillNaira:1000,totalShipmentWeightKg:5,outerCartonWeightKg:1,parcelCountInCarton:0,parcelActualWeightKg:1),throwsArgumentError);
    });
  });
}
