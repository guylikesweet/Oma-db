import 'package:flutter_test/flutter_test.dart';
import 'package:oma_mobile/features/shipping/shipment_cost_calculator.dart';

void main() {
  group('offline shipment landed-cost calculator', () {
    test('uses actual transaction debit to calculate RMB exchange rate', () {
      final result = calculateShipmentCosts(
        nairaDebited: 150000,
        totalRmbPaid: 10000,
        shippingBillNaira: 0,
        outerBoxWeightKg: 0,
        parcels: const [
          ShipmentParcelInput(
            name: 'Product A',
            unitPriceRmb: 20,
            productWeightKg: 1,
            quantity: 1,
          ),
        ],
      );

      expect(result.transactionRate, 15);
      expect(result.parcels.single.supplierUnitCostNaira, 300);
      expect(result.grandTotalNaira, 300);
    });

    test('shares carton weight equally across parcel lines and allocates freight', () {
      final result = calculateShipmentCosts(
        nairaDebited: 150000,
        totalRmbPaid: 10000,
        shippingBillNaira: 6000,
        outerBoxWeightKg: 0.5,
        parcels: const [
          ShipmentParcelInput(
            name: 'Parcel 1',
            unitPriceRmb: 10,
            productWeightKg: 2,
            quantity: 20,
          ),
          ShipmentParcelInput(
            name: 'Parcel 2',
            unitPriceRmb: 5,
            productWeightKg: 1,
            quantity: 10,
          ),
        ],
      );

      expect(result.totalBilledWeightKg, 3.5);
      expect(result.parcels[0].packagingWeightShareKg, 0.25);
      expect(result.parcels[1].packagingWeightShareKg, 0.25);
      expect(result.totalShippingNaira, closeTo(6000, 0.001));
      expect(
        result.parcels[0].shippingCostNaira +
            result.parcels[1].shippingCostNaira,
        closeTo(6000, 0.001),
      );
      expect(result.parcels[0].perUnitTotalNaira,
          closeTo(result.parcels[0].totalNaira / 20, 0.0001));
    });

    test('accepts carrier billed weight when it includes all entered weights', () {
      final result = calculateShipmentCosts(
        nairaDebited: 1000,
        totalRmbPaid: 100,
        shippingBillNaira: 3000,
        outerBoxWeightKg: 0.4,
        carrierBilledWeightKg: 2,
        parcels: const [
          ShipmentParcelInput(
            name: 'Bulk parcel',
            unitPriceRmb: 2,
            productWeightKg: 1,
            quantity: 5,
          ),
        ],
      );

      expect(result.totalBilledWeightKg, 2);
      expect(result.shippingRatePerKg, 1500);
      expect(result.parcels.single.packagingWeightShareKg, 0.4);
      expect(result.parcels.single.chargeableWeightKg, 2);
      expect(result.totalShippingNaira, 3000);
    });

    test('rejects a carrier weight that excludes the entered box or parcel weight', () {
      expect(
        () => calculateShipmentCosts(
          nairaDebited: 1000,
          totalRmbPaid: 100,
          shippingBillNaira: 3000,
          outerBoxWeightKg: 0.5,
          carrierBilledWeightKg: 1,
          parcels: const [
            ShipmentParcelInput(
              name: 'Parcel',
              unitPriceRmb: 2,
              productWeightKg: 1,
              quantity: 1,
            ),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('calculates repacking and courier-only costs without exchange-rate inputs', () {
      final result = calculateShipmentCosts(
        nairaDebited: 0,
        totalRmbPaid: 0,
        shippingBillNaira: 0,
        outerBoxWeightKg: 0,
        parcels: const [
          ShipmentParcelInput(
            name: 'Handling-only parcel',
            unitPriceRmb: 0,
            productWeightKg: 0,
            quantity: 3,
            repackingCostNaira: 1200,
            courierCostNaira: 800,
          ),
        ],
      );

      expect(result.transactionRate, 0);
      expect(result.totalRepackingNaira, 1200);
      expect(result.totalCourierNaira, 800);
      expect(result.grandTotalNaira, 2000);
    });

    test('allocates the complete carton and freight bill across 54 units', () {
      final result = calculateShipmentCosts(
        nairaDebited: 540000,
        totalRmbPaid: 30000,
        shippingBillNaira: 10000,
        outerBoxWeightKg: 1,
        parcels: const [
          ShipmentParcelInput(name: 'A', unitPriceRmb: 10, productWeightKg: 1, quantity: 20),
          ShipmentParcelInput(name: 'B', unitPriceRmb: 20, productWeightKg: 0.5, quantity: 10),
          ShipmentParcelInput(name: 'C', unitPriceRmb: 30, productWeightKg: 0.3, quantity: 3),
          ShipmentParcelInput(name: 'D', unitPriceRmb: 40, productWeightKg: 0.2, quantity: 1),
          ShipmentParcelInput(name: 'E', unitPriceRmb: 5, productWeightKg: 2, quantity: 20),
        ],
      );

      expect(result.parcels.fold<int>(0, (sum, parcel) => sum + parcel.quantity), 54);
      expect(result.totalBilledWeightKg, 5);
      expect(result.totalPackagingWeightKg, 1);
      expect(result.parcels.every((parcel) => parcel.packagingWeightShareKg == 0.2), isTrue);
      expect(result.totalShippingNaira, closeTo(10000, 0.001));
      expect(
        result.parcels.fold<double>(0, (sum, parcel) => sum + parcel.totalNaira),
        closeTo(result.grandTotalNaira, 0.001),
      );
    });

    test('rejects non-finite costs and carrier weights', () {
      expect(
        () => calculateShipmentCosts(
          nairaDebited: double.nan,
          totalRmbPaid: 100,
          shippingBillNaira: 0,
          outerBoxWeightKg: 0,
          parcels: const [
            ShipmentParcelInput(name: 'Parcel', unitPriceRmb: 1, productWeightKg: 1, quantity: 1),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => calculateShipmentCosts(
          nairaDebited: 100,
          totalRmbPaid: 10,
          shippingBillNaira: 100,
          outerBoxWeightKg: 0,
          carrierBilledWeightKg: double.infinity,
          parcels: const [
            ShipmentParcelInput(name: 'Parcel', unitPriceRmb: 1, productWeightKg: 1, quantity: 1),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('rejects invalid quantities and empty parcels', () {
      expect(
        () => calculateShipmentCosts(
          nairaDebited: 1000,
          totalRmbPaid: 100,
          shippingBillNaira: 0,
          outerBoxWeightKg: 0,
          parcels: const [
            ShipmentParcelInput(
              name: 'Parcel',
              unitPriceRmb: 2,
              productWeightKg: 1,
              quantity: 0,
            ),
          ],
        ),
        throwsArgumentError,
      );
    });
  });
}
