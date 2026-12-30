import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../brand_loader.dart';
import '../../data/api_client.dart';
import '../../data/local_database.dart';
import '../../product_photo.dart';
import '../../presentation/controllers/product_controller.dart';
import '../../presentation/controllers/sales_controller.dart';
import '../../presentation/providers/app_providers.dart';
import '../../core/network_errors.dart';
import '../inventory/barcode_scanner_page.dart';
import '../customers/customer_identity.dart';

class NewSalePage extends ConsumerStatefulWidget {
  const NewSalePage({
    super.key,
    this.stocked = false,
  });


  /// false = preorder sale (stock ignored, OMB-); true = stocked goods (stock
  /// checked and deducted, no shipping cost, OMBSTK-).
  final bool stocked;

  @override
  ConsumerState<NewSalePage> createState() => _NewSalePageState();
}

/// One product line on a sale. The same product can appear on several lines
/// (e.g. two colours of one case), each with its own quantity, price and variant.
/// Markup (as a percentage of cost) used to suggest a selling price for
/// STOCKED goods. Cheaper products carry a bigger markup:
///   cost 5,000 and below      -> 170%
///   cost 5,001 to 10,000      -> 150%
///   cost 10,001 and above     -> 100%
/// Returns null when the product has no usable cost.
int? stockMarkupPercent(double cost) {
  if (cost <= 0) return null;
  if (cost < 5001) return 170;
  if (cost < 10001) return 150;
  return 100;
}

/// Suggested price for ONE unit of a stocked product: cost plus its markup,
/// rounded to the nearest naira. Only a starting point — the seller can
/// change it per sale (e.g. to give a discount) and that edited price is
/// recorded for that sale alone; the product itself is never changed.
double? suggestedStockPrice(double cost) {
  final markup = stockMarkupPercent(cost);
  if (markup == null) return null;
  return (cost * (100 + markup) / 100).roundToDouble();
}

class _SaleLine {
  _SaleLine(this.product, {bool stocked = false}) {
    if (stocked) {
      final cost = double.tryParse('${product['cost'] ?? ''}');
      if (cost != null) {
        final savedMarkup = double.tryParse(
          '${product['markup_percent'] ?? ''}',
        );
        markup = savedMarkup != null && savedMarkup >= 0
            ? savedMarkup.round()
            : stockMarkupPercent(cost);
        suggestedPrice = markup == null
            ? null
            : (cost * (100 + markup!) / 100).roundToDouble();
        if (suggestedPrice != null) {
          price.text = suggestedPrice!.round().toString();
        }
      }
    }
  }

  final Map<String, dynamic> product;

  /// Suggested unit price and the markup it came from (stocked sales only).
  double? suggestedPrice;
  int? markup;
  final TextEditingController qty = TextEditingController(text: '1');
  final TextEditingController price = TextEditingController();
  final TextEditingController variant = TextEditingController();
  bool sharedSpaceEligible = false;

  int get id => product['id'] as int;
  int get quantity => int.tryParse(qty.text.trim()) ?? 0;
  double get unitPrice => double.tryParse(price.text.trim()) ?? 0;
  double get lineTotal => quantity * unitPrice;

  void dispose() {
    qty.dispose();
    price.dispose();
    variant.dispose();
  }
}

class _NewSalePageState extends ConsumerState<NewSalePage> {
  late bool _stocked;
  List<Map<String, dynamic>> _customerSuggestions = [];
  bool _customersLoading = true;
  final name = TextEditingController();
  final FocusNode customerNameFocus = FocusNode();
  final phone = TextEditingController();
  final address = TextEditingController();
  final city = TextEditingController();
  final state = TextEditingController();
  final notes = TextEditingController();

  List<Map<String, dynamic>> products = [];
  final List<_SaleLine> lines = [];

  String payment = 'Paid';
  bool loading = true;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    _stocked = widget.stocked;
    loading = false;
    _loadCustomerSuggestions();
  }

  Future<void> _loadCustomerSuggestions() async {
    List<dynamic> sales;
    try {
      sales = await ref.read(apiClientProvider).sales();
    } catch (_) {
      try {
        sales = await LocalDatabase.instance.cachedSales();
      } catch (_) {
        sales = const [];
      }
    }

    final suggestions = buildRecentCustomerSuggestions(sales);

    if (mounted) {
      setState(() {
        _customerSuggestions = suggestions;
        _customersLoading = false;
      });
    }
  }

  Future<void> _choosePreviousCustomer() async {
    if (_customerSuggestions.isEmpty) return;
    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .65,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 8, 18, 14),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Choose a previous customer',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                ),
              ),
              Expanded(
                child: ListView.separated(
                  itemCount: _customerSuggestions.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final customer = _customerSuggestions[index];
                    final customerName = customer['customer_name'].toString();
                    final customerPhone = customer['customer_phone'].toString();
                    final cityName = [
                      customer['customer_city'],
                      customer['customer_state'],
                    ].where((value) => value != null && value.toString().trim().isNotEmpty)
                      .join(', ');
                    return ListTile(
                      leading: CircleAvatar(
                        child: Text(customerName.isEmpty ? '?' : customerName[0].toUpperCase()),
                      ),
                      title: Text(customerName,
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text([
                        customerPhone,
                        if (cityName.isNotEmpty) cityName,
                      ].join(' • ')),
                      onTap: () => Navigator.pop(sheetContext, customer),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (selected == null || !mounted) return;
    setState(() {
      name.text = '${selected['customer_name'] ?? ''}';
      phone.text = '${selected['customer_phone'] ?? ''}';
      address.text = '${selected['customer_address'] ?? ''}';
      city.text = '${selected['customer_city'] ?? ''}';
      state.text = '${selected['customer_state'] ?? ''}';
    });
  }

  Future<void> _changeSaleMode(bool stocked) async {
    if (stocked == _stocked) return;
    if (lines.isNotEmpty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Change sale type?'),
          content: const Text(
            'Changing between stock sale and preorder clears the current item lines because the two sale types have different stock and shipping rules. Customer details will be kept.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep current sale')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Change sale type')),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    for (final line in lines) {
      line.dispose();
    }
    setState(() {
      lines.clear();
      _stocked = stocked;
      payment = 'Paid';
    });
  }

  @override
  void dispose() {
    for (final line in lines) {
      line.dispose();
    }

    for (final c in [name, phone, address, city, state, notes]) {
      c.dispose();
    }
    customerNameFocus.dispose();

    super.dispose();
  }

  /// Total quantity of one product across every line (stocked sales are
  /// limited by stock, and two lines of the same product share that stock).
  int usedQty(int productId, {_SaleLine? except}) {
    var total = 0;
    for (final line in lines) {
      if (line.id == productId && line != except) {
        total += line.quantity;
      }
    }
    return total;
  }

  double get saleTotal => lines.fold(0.0, (sum, line) => sum + line.lineTotal);

  Future<void> addProduct(List<Map<String, dynamic>> availableProducts) async {
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ProductPickerSheet(
        products: availableProducts,
        stocked: _stocked,
        api: ref.read(apiClientProvider),
      ),
    );

    if (picked == null || !mounted) return;

    setState(() => lines.add(_SaleLine(picked, stocked: _stocked)));
  }

  Future<void> addCustomPreorderItem() async {
    final controllers = List.generate(7, (_) => TextEditingController());
    final nameController = controllers[0];
    final descriptionController = controllers[1];
    final supplierCostController = controllers[2];
    final lengthController = controllers[3];
    final widthController = controllers[4];
    final heightController = controllers[5];
    final weightController = controllers[6];
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Custom preorder item'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: nameController, textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Product name *')),
              TextField(controller: descriptionController, maxLines: 2,
                decoration: const InputDecoration(labelText: 'Description / specifications')),
              TextField(controller: supplierCostController, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Supplier cost per unit *', prefixText: '₦')),
              const SizedBox(height: 8),
              const Align(alignment: Alignment.centerLeft, child: Text('Product dimensions (cm)', style: TextStyle(fontWeight: FontWeight.w800))),
              Row(children: [
                Expanded(child: TextField(controller: lengthController, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Length *'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: widthController, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Width *'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: heightController, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Height *'))),
              ]),
              TextField(controller: weightController, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Actual weight per unit (kg) *')),
              const SizedBox(height: 8),
              const Text('Selling price and quantity are set on the order line after adding this item.', style: TextStyle(fontSize: 12)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(onPressed: () {
            final values = controllers.map((item) => item.text.trim()).toList();
            final numeric = values.skip(2).map((value) => double.tryParse(value)).toList();
            if (values[0].isEmpty || numeric.any((value) => value == null || value <= 0)) {
              ScaffoldMessenger.of(dialogContext).showSnackBar(const SnackBar(content: Text('Enter a name and valid positive cost, dimensions and weight.')));
              return;
            }
            Navigator.pop(dialogContext, {
              'id': -1, 'name': values[0], 'is_custom': true,
              'custom_product_name': values[0],
              'custom_product_description': values[1],
              'custom_supplier_cost': numeric[0]!.toStringAsFixed(2),
              'custom_length_cm': numeric[1]!.toString(),
              'custom_width_cm': numeric[2]!.toString(),
              'custom_height_cm': numeric[3]!.toString(),
              'custom_actual_weight_kg': numeric[4]!.toString(),
            });
          }, child: const Text('Add item')),
        ],
      ),
    );
    for (final controller in controllers) { controller.dispose(); }
    if (result != null && mounted) {
      setState(() => lines.add(_SaleLine(result, stocked: false)));
    }
  }

  void removeLine(_SaleLine line) {
    setState(() => lines.remove(line));
    line.dispose();
  }

  void changeQty(_SaleLine line, int delta) {
    final next = line.quantity + delta;
    if (next < 1) return;

    if (_stocked) {
      final stock = line.product['stock'] as int? ?? 0;
      if (usedQty(line.id, except: line) + next > stock) return;
    }

    setState(() => line.qty.text = '$next');
  }

  void toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> save() async {
    if (lines.isEmpty) {
      toast('Add at least one product.');
      return;
    }

    final items = <Map<String, dynamic>>[];

    for (final line in lines) {
      final label = '${line.product['name']}';

      if (line.quantity <= 0) {
        toast('Enter a quantity of 1 or more for $label.');
        return;
      }

      final price = double.tryParse(line.price.text.trim());
      if (price == null || price < 0) {
        toast('Enter a valid price for $label.');
        return;
      }

      if (_stocked) {
        final stock = line.product['stock'] as int? ?? 0;
        if (usedQty(line.id) > stock) {
          toast('Not enough stock for $label (have $stock).');
          return;
        }
      }

      final variant = line.variant.text.trim();

      items.add({
        if (line.product['is_custom'] != true) 'product_id': line.id,
        if (line.product['is_custom'] == true) ...{
          'custom_product_name': line.product['custom_product_name'],
          'custom_product_description': line.product['custom_product_description'],
          'custom_supplier_cost': line.product['custom_supplier_cost'],
          'custom_length_cm': line.product['custom_length_cm'],
          'custom_width_cm': line.product['custom_width_cm'],
          'custom_height_cm': line.product['custom_height_cm'],
          'custom_actual_weight_kg': line.product['custom_actual_weight_kg'],
        },
        'qty': line.quantity,
        'unit_price': price.toStringAsFixed(2),
        if (variant.isNotEmpty) 'variant_note': variant,
        if (!_stocked && line.sharedSpaceEligible) 'shared_space_eligible': true,
      });
    }

    setState(() => saving = true);

    try {
      String message;

      if (kIsWeb) {
        // No offline mode on web — create it for real, right now.
        await ref.read(createSaleControllerProvider).online(
          customerName: name.text,
          customerPhone: phone.text,
          customerAddress: address.text,
          customerCity: city.text,
          customerState: state.text,
          paymentStatus: payment,
          notes: notes.text,
          items: items,
          saleType: _stocked ? 'stock' : 'preorder',
        );
        message = 'Sale created.';
      } else {
        await ref.read(createSaleControllerProvider).offline(
          customerName: name.text,
          customerPhone: phone.text,
          customerAddress: address.text,
          customerCity: city.text,
          customerState: state.text,
          paymentStatus: payment,
          notes: notes.text,
          items: items,
          saleType: _stocked ? 'stock' : 'preorder',
        );

        // The sale is always written locally first (that's what makes the
        // app work offline at all) — but whether it then syncs immediately
        // depends on whether we're actually online right now. Check instead
        // of always claiming "offline", and try a real sync so the message
        // reflects what happened rather than a guess.
        final connectivityResult = await Connectivity().checkConnectivity();
        final isOnline = !connectivityResult.contains(ConnectivityResult.none);

        message = 'Sale saved — will sync once you\'re back online.';
        if (isOnline) {
          try {
            await ref.read(syncRepositoryProvider).syncOnce();
            message = 'Sale saved and synced.';
          } catch (_) {
            message = 'Sale saved — will sync shortly.';
          }
        }
      }

      if (mounted) {
        toast(message);
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        toast(userFacingError(e));
      }
    } finally {
      if (mounted) {
        setState(() => saving = false);
      }
    }
  }

  Widget buildLine(int index, _SaleLine line) {
    final stock = line.product['stock'] as int? ?? 0;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            line.product['is_custom'] == true
                ? Container(width: 54, height: 54, decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(14)), child: Icon(Icons.edit_note_rounded, color: scheme.onPrimaryContainer))
                : ProductPhoto(
                    api: ref.read(apiClientProvider),
                    productId: line.id,
                    hasImage: line.product['has_image'] == true || line.product['has_image'] == 1 || '${line.product['has_image']}'.toLowerCase() == 'true',
                    size: 54,
                    borderRadius: 14,
                  ),
            const SizedBox(width: 10),
            Container(width: 30, height: 30,
              decoration: BoxDecoration(color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(10)),
              alignment: Alignment.center,
              child: Text('${index + 1}', style: TextStyle(
                color: scheme.onPrimaryContainer, fontWeight: FontWeight.w900))),
            const SizedBox(width: 10),
            Expanded(child: Text('${line.product['name']}',
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14))),
            IconButton(
              tooltip: 'Remove product',
              onPressed: () => removeLine(line),
              icon: Icon(Icons.delete_outline_rounded, color: scheme.error),
            ),
          ]),
          if (_stocked)
            Padding(
              padding: const EdgeInsets.only(left: 40, bottom: 8),
              child: Text('Available stock: $stock',
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
            ),
          TextField(
            controller: line.variant,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Variant (optional)',
              hintText: 'e.g. Red, Large',
              prefixIcon: Icon(Icons.tune_rounded),
            ),
          ),
          if (!_stocked)
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: line.sharedSpaceEligible,
              onChanged: (value) => setState(() => line.sharedSpaceEligible = value),
              title: const Text('Can accommodate other customers’ goods',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              subtitle: const Text('May qualify for a shared-space shipping discount',
                style: TextStyle(fontSize: 11)),
            ),
          const SizedBox(height: 10),
          Row(children: [
            IconButton.filledTonal(
              onPressed: () => changeQty(line, -1),
              icon: const Icon(Icons.remove_rounded)),
            SizedBox(width: 62, child: TextField(
              controller: line.qty,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Qty'),
            )),
            IconButton.filledTonal(
              onPressed: () => changeQty(line, 1),
              icon: const Icon(Icons.add_rounded)),
            const SizedBox(width: 10),
            Expanded(child: TextField(
              controller: line.price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Unit price', prefixText: '₦'),
            )),
          ]),
          if (line.lineTotal > 0)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Line total  ₦${line.lineTotal.toStringAsFixed(2)}',
                  style: TextStyle(fontWeight: FontWeight.w800,
                    color: scheme.primary, fontSize: 12)),
              ),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final productState = ref.watch(productsProvider(_stocked));
    final availableProducts =
        productState.valueOrNull ?? const <Map<String, dynamic>>[];
    final scheme = Theme.of(context).colorScheme;

    Widget section(String title, String subtitle, IconData icon) => Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Row(children: [
        Container(width: 34, height: 34,
          decoration: BoxDecoration(color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(11)),
          child: Icon(icon, size: 18, color: scheme.onPrimaryContainer)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
          Text(subtitle, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
        ])),
      ]),
    );

    if (productState.isLoading && productState.valueOrNull == null) {
      return const Scaffold(body: Center(child: BrandLoader()));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(_stocked ? 'New stock sale' : 'New preorder'),
      ),
      body: loading
        ? const Center(child: BrandLoader())
        : Column(children: [
          Expanded(child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 22),
            children: [
              Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(4, 2, 4, 9),
                        child: Text('SALE TYPE', style: TextStyle(
                          fontSize: 10, fontWeight: FontWeight.w900,
                          letterSpacing: .8)),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment<bool>(
                              value: false,
                              icon: Icon(Icons.shopping_bag_outlined),
                              label: Text('Preorder'),
                            ),
                            ButtonSegment<bool>(
                              value: true,
                              icon: Icon(Icons.inventory_2_outlined),
                              label: Text('Stock sale'),
                            ),
                          ],
                          selected: {_stocked},
                          onSelectionChanged: (selection) =>
                              _changeSaleMode(selection.first),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 19),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF062F24), Color(0xFF087653), Color(0xFF0C5942)],
                  ),
                  borderRadius: BorderRadius.circular(23),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF07583F).withValues(alpha: .16),
                      blurRadius: 22,
                      offset: const Offset(0, 9),
                    ),
                  ],
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('OMA  /  ORDER DESK',
                      style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9,
                        fontWeight: FontWeight.w900, letterSpacing: 1.3)),
                    const SizedBox(height: 8),
                    Text(_stocked ? 'Stock sale' : 'New preorder',
                      style: const TextStyle(color: Colors.white, fontSize: 23,
                        fontWeight: FontWeight.w900, letterSpacing: -.7)),
                    const SizedBox(height: 5),
                    Text(
                      _stocked
                        ? 'Available stock is checked and deducted. Delivery is settled separately.'
                        : 'Build the customer order, one detail at a time.',
                      style: TextStyle(fontSize: 11, height: 1.4,
                        color: Colors.white.withValues(alpha: .78))),
                  ])),
                  const SizedBox(width: 12),
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFC4300).withValues(alpha: .18),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFFC4300).withValues(alpha: .32)),
                    ),
                    child: Icon(
                      _stocked ? Icons.inventory_2_rounded : Icons.shopping_bag_rounded,
                      color: const Color(0xFFFFA17B), size: 27,
                    ),
                  ),
                ]),
              ),
              section('Customer details', 'Who are we preparing this order for?',
                Icons.person_outline_rounded),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _customerSuggestions.isEmpty
                            ? null
                            : _choosePreviousCustomer,
                        icon: _customersLoading
                            ? const SizedBox(width: 15, height: 15,
                                child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.history_rounded, size: 17),
                        label: Text(_customersLoading
                            ? 'Loading previous customers…'
                            : 'Use previous customer (${_customerSuggestions.length})'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    RawAutocomplete<Map<String, dynamic>>(
                      textEditingController: name,
                      focusNode: customerNameFocus,
                      displayStringForOption: (customer) =>
                          '${customer['customer_name'] ?? ''}',
                      optionsBuilder: (value) {
                        final query = value.text.trim().toLowerCase();
                        if (query.isEmpty) {
                          return const Iterable<Map<String, dynamic>>.empty();
                        }
                        return _customerSuggestions.where((customer) {
                          final customerName =
                              '${customer['customer_name'] ?? ''}'.toLowerCase();
                          final customerPhone =
                              '${customer['customer_phone'] ?? ''}'
                                  .replaceAll(RegExp(r'[^0-9+]'), '')
                                  .toLowerCase();
                          final phoneQuery =
                              query.replaceAll(RegExp(r'[^0-9+]'), '');
                          return customerName.contains(query) ||
                              (phoneQuery.isNotEmpty &&
                                  customerPhone.contains(phoneQuery));
                        }).take(8);
                      },
                      onSelected: (customer) {
                        setState(() {
                          name.text = '${customer['customer_name'] ?? ''}';
                          phone.text = '${customer['customer_phone'] ?? ''}';
                          address.text = '${customer['customer_address'] ?? ''}';
                          city.text = '${customer['customer_city'] ?? ''}';
                          state.text = '${customer['customer_state'] ?? ''}';
                        });
                      },
                      fieldViewBuilder: (context, controller, focusNode, onSubmitted) =>
                        TextField(
                          controller: controller,
                          focusNode: focusNode,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Customer name',
                            hintText: 'Start typing a previous customer name',
                            prefixIcon: Icon(Icons.person_outline_rounded)),
                        ),
                      optionsViewBuilder: (context, onSelected, options) =>
                        Align(
                          alignment: Alignment.topLeft,
                          child: Material(
                            elevation: 8,
                            borderRadius: BorderRadius.circular(14),
                            clipBehavior: Clip.antiAlias,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxHeight: 280, maxWidth: 520),
                              child: ListView(
                                padding: EdgeInsets.zero,
                                shrinkWrap: true,
                                children: options.map((customer) =>
                                  ListTile(
                                    dense: true,
                                    leading: const Icon(Icons.history_rounded),
                                    title: Text(
                                      '${customer['customer_name'] ?? ''}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800)),
                                    subtitle: Text([
                                      '${customer['customer_phone'] ?? ''}',
                                      '${customer['customer_city'] ?? ''}',
                                      '${customer['customer_state'] ?? ''}',
                                    ].where((v) => v.trim().isNotEmpty).join(' • ')),
                                    onTap: () => onSelected(customer),
                                  )).toList(),
                              ),
                            ),
                          ),
                        ),
                    ),
                    const SizedBox(height: 10),
                    TextField(controller: phone, keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Phone / WhatsApp number',
                        prefixIcon: Icon(Icons.phone_outlined))),
                    const SizedBox(height: 10),
                    TextField(controller: address,
                      decoration: const InputDecoration(
                        labelText: 'Address',
                        prefixIcon: Icon(Icons.location_on_outlined))),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(child: TextField(controller: city,
                        decoration: const InputDecoration(labelText: 'City (optional)'))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: state,
                        decoration: const InputDecoration(labelText: 'State'))),
                    ]),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: payment,
                      decoration: InputDecoration(
                        labelText: _stocked ? 'Payment status' : 'Payment type',
                        prefixIcon: const Icon(Icons.payments_outlined)),
                      items: _stocked
                          ? const [
                              DropdownMenuItem(value: 'Paid', child: Text('Paid')),
                              DropdownMenuItem(value: 'Pending', child: Text('Pending')),
                              DropdownMenuItem(value: 'Refunded', child: Text('Refunded')),
                            ]
                          : const [
                              DropdownMenuItem(value: 'Paid', child: Text('Paid in full')),
                              DropdownMenuItem(value: 'Pay Small Small', child: Text('Pay Small Small')),
                            ],
                      onChanged: (v) { if (v != null) setState(() => payment = v); },
                    ),
                    if (!_stocked && payment == 'Pay Small Small')
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF4EC),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFF6C7AD)),
                          ),
                          child: const Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.account_balance_wallet_rounded,
                                color: Color(0xFFB94B1C), size: 19),
                              SizedBox(width: 9),
                              Expanded(child: Text(
                                'This preorder will be managed as Pay Small Small. '
                                'Open its payment history after saving to record each verified instalment. '
                                'The server calculates the first-payment minimum privately.',
                                style: TextStyle(color: Color(0xFF7C3C20),
                                  fontSize: 11, height: 1.4, fontWeight: FontWeight.w600),
                              )),
                            ],
                          ),
                        ),
                      ),
                  ]),
                ),
              ),
              section('Order items', 'Add products and set quantity and price.',
                Icons.shopping_basket_outlined),
              if (lines.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 18),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(17),
                    border: Border.all(color: scheme.outlineVariant)),
                  child: Column(children: [
                    Icon(Icons.add_shopping_cart_rounded, size: 32,
                      color: scheme.onSurfaceVariant),
                    const SizedBox(height: 8),
                    const Text('No products added yet.',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('Choose an item to start this sale.',
                      style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                  ]),
                )
              else
                for (var i = 0; i < lines.length; i++) buildLine(i, lines[i]),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                onPressed: () => addProduct(availableProducts),
                icon: const Icon(Icons.add_rounded),
                label: Text(lines.isEmpty ? 'Add a product' : 'Add another product'),
              ),
              if (!_stocked) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  onPressed: addCustomPreorderItem,
                  icon: const Icon(Icons.playlist_add_rounded),
                  label: const Text('Add a custom preorder item'),
                ),
              ],
              section('Additional information', 'Optional notes for the team.',
                Icons.notes_rounded),
              TextField(
                controller: notes,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Order notes',
                  alignLabelWithHint: true,
                  prefixIcon: Icon(Icons.edit_note_rounded)),
              ),
            ],
          )),
          Container(
            padding: EdgeInsets.fromLTRB(16, 12, 16,
              12 + MediaQuery.viewPaddingOf(context).bottom),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest,
              border: Border(top: BorderSide(color: scheme.outlineVariant)),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .05),
                blurRadius: 16, offset: const Offset(0, -4))]),
            child: Row(children: [
              Expanded(child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('SALE TOTAL', style: TextStyle(fontSize: 9,
                    letterSpacing: 1, fontWeight: FontWeight.w900,
                    color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 2),
                  Text('₦${saleTotal.toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                ],
              )),
              const SizedBox(width: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                onPressed: saving ? null : save,
                icon: saving
                  ? const SizedBox(width: 17, height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.check_rounded),
                label: Text(saving ? 'Saving…' : 'Save sale'),
              ),
            ]),
          ),
        ]),
    );
  }

}

/// Search-and-pick sheet for adding a product to a sale.
///
/// The search text lives in this widget's own State (not in a builder
/// closure), so when the keyboard opens/closes or the screen resizes the
/// list always matches what is typed. Otherwise the list can silently reset
/// to the full catalogue and a tap lands on a different product.
class _ProductPickerSheet extends StatefulWidget {
  const _ProductPickerSheet({
    required this.products,
    required this.stocked,
    required this.api,
  });

  final List<Map<String, dynamic>> products;
  final bool stocked;
  final ApiClient api;

  @override
  State<_ProductPickerSheet> createState() => _ProductPickerSheetState();
}

class _ProductPickerSheetState extends State<_ProductPickerSheet> {
  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = search.text.trim().toLowerCase();

    final matches = widget.products.where((p) {
      final name = (p['name'] ?? '').toString().toLowerCase();
      final sku = (p['sku'] ?? '').toString().toLowerCase();
      final barcode = (p['barcode'] ?? '').toString().toLowerCase();
      final id = (p['id'] ?? '').toString().toLowerCase();
      return name.contains(query) ||
          sku.contains(query) ||
          barcode.contains(query) ||
          id == query;
    }).toList();

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: search,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Search products',
                  prefixIcon: Icon(Icons.search),
                  suffixIcon: IconButton(
                    tooltip: 'Scan barcode or QR code',
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    onPressed: () async {
                      final code = await Navigator.of(context).push<String>(
                        MaterialPageRoute(
                          builder: (_) => const BarcodeScannerPage(),
                        ),
                      );
                      if (code == null || !mounted) return;
                      search.text = code;
                      setState(() {});
                    },
                  ),
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            Expanded(
              child: matches.isEmpty
                  ? const Center(child: Text('No matching products.'))
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (_, i) {
                        final product = matches[i];

                        return ListTile(
                          key: ValueKey(product['id']),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                          leading: ProductPhoto(
                            api: widget.api,
                            productId: product['id'] as int,
                            hasImage: product['has_image'] == true ||
                                product['has_image'] == 1 ||
                                '${product['has_image']}'.toLowerCase() == 'true',
                            size: 58,
                            borderRadius: 14,
                          ),
                          title: Text('${product['name']}', maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: widget.stocked
                              ? Text('Stock: ${product['stock']}')
                              : Text(product['sku']?.toString() ?? 'Tap to add to order'),
                          trailing: const Icon(Icons.add_circle_outline_rounded),
                          onTap: () => Navigator.pop(context, product),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

