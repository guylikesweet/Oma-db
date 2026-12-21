import 'package:flutter/material.dart';

import 'shipment_cost_calculator.dart';

class _ParcelFields {
  _ParcelFields()
      : name = TextEditingController(),
        rmb = TextEditingController(),
        weight = TextEditingController(),
        quantity = TextEditingController(text: '1'),
        repacking = TextEditingController(text: '0'),
        courier = TextEditingController(text: '0');

  final TextEditingController name;
  final TextEditingController rmb;
  final TextEditingController weight;
  final TextEditingController quantity;
  final TextEditingController repacking;
  final TextEditingController courier;

  void dispose() {
    name.dispose();
    rmb.dispose();
    weight.dispose();
    quantity.dispose();
    repacking.dispose();
    courier.dispose();
  }
}

/// Available before sign-in and from More Features. All calculations happen
/// synchronously on-device; this page never constructs or calls an API client.
class ShippingCostCalculatorPage extends StatefulWidget {
  const ShippingCostCalculatorPage({super.key});

  @override
  State<ShippingCostCalculatorPage> createState() =>
      _ShippingCostCalculatorPageState();
}

class _ShippingCostCalculatorPageState
    extends State<ShippingCostCalculatorPage> {
  final _nairaDebited = TextEditingController();
  final _rmbPaid = TextEditingController();
  final _shippingBill = TextEditingController(text: '0');
  final _boxWeight = TextEditingController(text: '0');
  final _carrierWeight = TextEditingController();
  final List<_ParcelFields> _parcels = [_ParcelFields()];
  ShipmentCostResult? _result;
  String? _error;

  @override
  void dispose() {
    _nairaDebited.dispose();
    _rmbPaid.dispose();
    _shippingBill.dispose();
    _boxWeight.dispose();
    _carrierWeight.dispose();
    for (final parcel in _parcels) {
      parcel.dispose();
    }
    super.dispose();
  }

  double _number(TextEditingController controller, String label) {
    final value = double.tryParse(controller.text.trim().replaceAll(',', ''));
    if (value == null || !value.isFinite) {
      throw FormatException('Enter a valid $label.');
    }
    return value;
  }

  double _numberOrZero(TextEditingController controller, String label) {
    if (controller.text.trim().isEmpty) return 0;
    return _number(controller, label);
  }

  void _calculate() {
    FocusScope.of(context).unfocus();
    try {
      final inputs = _parcels.map((fields) {
        final quantityValue = _number(fields.quantity, 'quantity');
        if (quantityValue != quantityValue.roundToDouble()) {
          throw const FormatException('Quantity must be a whole number.');
        }
        return ShipmentParcelInput(
          name: fields.name.text.trim(),
          unitPriceRmb: _numberOrZero(fields.rmb, 'unit price in yuan'),
          productWeightKg: _numberOrZero(fields.weight, 'parcel product weight'),
          quantity: quantityValue.toInt(),
          repackingCostNaira: _numberOrZero(fields.repacking, 'repacking cost'),
          courierCostNaira: _numberOrZero(fields.courier, 'courier cost'),
        );
      }).toList(growable: false);

      final carrierWeightText = _carrierWeight.text.trim();
      final result = calculateShipmentCosts(
        nairaDebited: _numberOrZero(_nairaDebited, 'Naira debited'),
        totalRmbPaid: _numberOrZero(_rmbPaid, 'total yuan paid'),
        shippingBillNaira: _numberOrZero(_shippingBill, 'shipping bill'),
        outerBoxWeightKg: _numberOrZero(_boxWeight, 'outer box weight'),
        parcels: inputs,
        carrierBilledWeightKg: carrierWeightText.isEmpty
            ? null
            : _number(_carrierWeight, 'carrier billed weight'),
      );
      setState(() {
        _result = result;
        _error = null;
      });
    } on FormatException catch (error) {
      setState(() {
        _error = error.message;
        _result = null;
      });
    } on ArgumentError catch (error) {
      setState(() {
        _error = error.message?.toString() ?? 'Check the entered values.';
        _result = null;
      });
    }
  }

  void _addParcel() {
    setState(() {
      _parcels.add(_ParcelFields());
      _result = null;
    });
  }

  void _removeParcel(int index) {
    if (_parcels.length == 1) return;
    setState(() {
      _parcels.removeAt(index).dispose();
      _result = null;
    });
  }

  String _money(double value) =>
      '₦${value.toStringAsFixed(2).replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
        (match) => '${match[1]},',
      )}';

  Widget _sectionTitle(String title, String subtitle, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: scheme.onPrimaryContainer),
        ),
        const SizedBox(width: 11),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(
              fontSize: 15, fontWeight: FontWeight.w900)),
            const SizedBox(height: 2),
            Text(subtitle, style: TextStyle(
              fontSize: 11, color: scheme.onSurfaceVariant)),
          ],
        )),
      ]),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? prefix,
    String? suffix,
    TextInputType keyboard = const TextInputType.numberWithOptions(decimal: true),
  }) => TextField(
    controller: controller,
    keyboardType: keyboard,
    onChanged: (_) => setState(() => _result = null),
    decoration: InputDecoration(
      labelText: label,
      prefixText: prefix,
      suffixText: suffix,
      border: const OutlineInputBorder(),
      isDense: true,
    ),
  );

  Widget _parcelCard(int index, _ParcelFields fields) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Parcel ${index + 1}',
              style: const TextStyle(fontWeight: FontWeight.w900))),
            if (_parcels.length > 1)
              IconButton(
                tooltip: 'Remove parcel',
                onPressed: () => _removeParcel(index),
                icon: Icon(Icons.delete_outline, color: scheme.error),
              ),
          ]),
          _field(fields.name, 'Product / parcel description',
            keyboard: TextInputType.text),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: _field(fields.rmb, 'Unit price (optional)', prefix: '¥')),
            const SizedBox(width: 9),
            Expanded(child: _field(fields.quantity, 'Units / pcs',
              keyboard: TextInputType.number)),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: _field(fields.weight, 'Product weight (optional)', suffix: 'kg')),
            const SizedBox(width: 9),
            Expanded(child: _field(fields.repacking, 'Repacking', prefix: '₦')),
          ]),
          const SizedBox(height: 10),
          _field(fields.courier, 'Additional courier cost (optional)', prefix: '₦'),
          const SizedBox(height: 5),
          Text('Enter the combined product weight for this parcel line. '
            'If it contains 20 pieces, enter 20 as the quantity.',
            style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
        ]),
      ),
    );
  }

  Widget _summary(ShipmentCostResult result) {
    final scheme = Theme.of(context).colorScheme;
    Widget totalRow(String label, double value, {bool strong = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(
              fontSize: strong ? 13 : 12,
              fontWeight: strong ? FontWeight.w900 : FontWeight.w600))),
            Text(_money(value), style: TextStyle(
              fontSize: strong ? 15 : 12,
              fontWeight: FontWeight.w900,
              fontFeatures: const [])),
          ]),
        );

    return Card(
      color: scheme.primaryContainer.withValues(alpha: .35),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(child: Text('Shipment cost summary',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900))),
            Icon(Icons.offline_bolt_rounded, color: scheme.primary),
          ]),
          const SizedBox(height: 8),
          Text('Transaction rate: ${result.transactionRate.toStringAsFixed(4)} NGN / RMB'),
          Text('Shipping rate: ${_money(result.shippingRatePerKg)} per kg'),
          Text('Carrier billed weight: ${result.totalBilledWeightKg.toStringAsFixed(3)} kg'),
          Text('Outer box weight: ${result.totalPackagingWeightKg.toStringAsFixed(3)} kg'),
          const Divider(height: 22),
          totalRow('Supplier cost', result.totalSupplierNaira),
          totalRow('Air shipping (including box weight)', result.totalShippingNaira),
          totalRow('Repacking', result.totalRepackingNaira),
          totalRow('Additional courier', result.totalCourierNaira),
          const Divider(height: 22),
          totalRow('TOTAL LANDED COST', result.grandTotalNaira, strong: true),
          const SizedBox(height: 14),
          const Text('PARCEL BREAKDOWN', style: TextStyle(
            fontSize: 10, letterSpacing: 1, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          for (final parcel in result.parcels)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${parcel.name} • ${parcel.quantity} pcs',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text('Supplier / unit: ${_money(parcel.supplierUnitCostNaira)}'),
                Text('Shared box weight: ${parcel.packagingWeightShareKg.toStringAsFixed(3)} kg'),
                Text('Carrier-billed weight allocated: ${parcel.chargeableWeightKg.toStringAsFixed(3)} kg'),
                Text('Shipping / parcel: ${_money(parcel.shippingCostNaira)}'),
                Text('Total / parcel: ${_money(parcel.totalNaira)}'),
                Text('Landed cost / unit: ${_money(parcel.perUnitTotalNaira)}',
                  style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w900)),
              ]),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Shipping cost calculator'),
        actions: [
          IconButton(
            tooltip: 'Clear calculator',
            onPressed: () {
              setState(() {
                for (final parcel in _parcels) {
                  parcel.dispose();
                }
                _parcels
                  ..clear()
                  ..add(_ParcelFields());
                _nairaDebited.clear();
                _rmbPaid.clear();
                _shippingBill.text = '0';
                _boxWeight.text = '0';
                _carrierWeight.clear();
                _result = null;
                _error = null;
              });
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
        children: [
          Container(
            padding: const EdgeInsets.all(17),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [scheme.primary, scheme.primary.withValues(alpha: .82)],
              ),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Row(children: [
              Icon(Icons.calculate_rounded, color: Colors.white, size: 34),
              SizedBox(width: 13),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Works without sign-in or internet',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
                  SizedBox(height: 4),
                  Text('Calculations stay on this device. No server connection is used.',
                    style: TextStyle(color: Colors.white, fontSize: 11, height: 1.4)),
                ],
              )),
            ]),
          ),
          _sectionTitle('Transaction exchange rate',
            'Use the actual amount debited for the supplier payment. Leave both fields blank for non-supplier calculations.', Icons.currency_exchange),
          Row(children: [
            Expanded(child: _field(_nairaDebited, 'Naira debited', prefix: '₦')),
            const SizedBox(width: 10),
            Expanded(child: _field(_rmbPaid, 'Total yuan paid', prefix: '¥')),
          ]),
          const SizedBox(height: 7),
          Text('Transaction rate = Naira debited ÷ total yuan paid. '
            'Each product supplier cost = its yuan unit price × this rate.',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.4)),
          _sectionTitle('Air shipping and outer carton',
            'Enter the carrier bill and weigh the outer box before adding parcels.',
            Icons.inventory_2_outlined),
          _field(_shippingBill, 'Total air-shipping company bill', prefix: '₦'),
          const SizedBox(height: 10),
          _field(_boxWeight, 'Outer box / carton weight', suffix: 'kg'),
          const SizedBox(height: 10),
          _field(_carrierWeight, 'Carrier billed total weight (optional)', suffix: 'kg'),
          const SizedBox(height: 6),
          Text('Leave carrier billed weight empty to use the sum of parcel weights '
            'plus outer box weight. If supplied, it must not be less than that sum. '
            'The outer box weight is shared equally across all parcel lines.',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.4)),
          _sectionTitle('Parcels and products',
            'Add one line for each separately weighed parcel or group of identical items.',
            Icons.widgets_outlined),
          for (var i = 0; i < _parcels.length; i++)
            _parcelCard(i, _parcels[i]),
          OutlinedButton.icon(
            onPressed: _addParcel,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add another parcel'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(_error!, style: TextStyle(
                color: scheme.onErrorContainer, fontWeight: FontWeight.w700)),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _calculate,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            icon: const Icon(Icons.calculate_outlined),
            label: const Text('Calculate landed costs'),
          ),
          if (_result != null) ...[
            const SizedBox(height: 18),
            _summary(_result!),
          ],
        ],
      ),
    );
  }
}
