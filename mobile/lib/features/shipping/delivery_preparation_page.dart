import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image/image.dart' as img;
import 'package:url_launcher/url_launcher.dart';

import '../../data/api_client.dart';

class DeliveryPreparationPage extends StatefulWidget {
  const DeliveryPreparationPage({super.key, required this.api, required this.delivery, this.parcel});
  final ApiClient api;
  final Map<String, dynamic> delivery;
  final Map<String, dynamic>? parcel;

  @override
  State<DeliveryPreparationPage> createState() => _DeliveryPreparationPageState();
}

class _DeliveryPreparationPageState extends State<DeliveryPreparationPage> {
  late final int id;
  late final int? parcelId;
  late final TextEditingController phone;
  late final TextEditingController origin;
  late final TextEditingController weight;
  late final TextEditingController length;
  late final TextEditingController width;
  late final TextEditingController height;
  late final TextEditingController distance;
  late final TextEditingController duration;
  late final TextEditingController tracking;
  late final TextEditingController courierPhone;
  late final TextEditingController remarks;
  late final TextEditingController address;
  final ImagePicker picker = ImagePicker();

  List<Map<String, dynamic>> companies = [];
  String? deliveryType;
  String? routeType;
  int? companyId;
  bool phoneConfirmed = false;
  String salePhoneAtLoad = '';
  bool loading = true;
  bool saving = false;
  String? error;
  Uint8List? openedBytes;
  Uint8List? sealedBytes;
  Uint8List? collageBytes;
  Map<String, dynamic>? quote;

  @override
  void initState() {
    super.initState();
    id = widget.delivery['id'] as int;
    parcelId = widget.parcel?['id'] as int?;
    final d = widget.parcel ?? widget.delivery;
    phone = TextEditingController(text: '${d['customer_phone'] ?? d['customer_contact_phone'] ?? ''}');
    origin = TextEditingController(text: '${widget.delivery['handler_origin'] ?? d['handler_origin'] ?? ''}');
    weight = TextEditingController(text: '${d['package_weight_kg'] ?? ''}');
    length = TextEditingController(text: '${d['package_length_cm'] ?? ''}');
    width = TextEditingController(text: '${d['package_width_cm'] ?? ''}');
    height = TextEditingController(text: '${d['package_height_cm'] ?? ''}');
    distance = TextEditingController(text: '${widget.delivery['route_distance_km'] ?? d['route_distance_km'] ?? ''}');
    duration = TextEditingController(text: '${widget.delivery['route_duration_minutes'] ?? d['route_duration_minutes'] ?? ''}');
    tracking = TextEditingController(text: '${d['courier_tracking_number'] ?? ''}');
    courierPhone = TextEditingController(text: '${widget.delivery['courier_phone'] ?? ''}');
    remarks = TextEditingController(text: '${d['remarks'] ?? ''}');
    address = TextEditingController(text: '${d['delivery_address'] ?? ''}');
    final run = widget.delivery;
    if (run['delivery_type'] != null) deliveryType = run['delivery_type'].toString();
    if (run['route_type'] != null) routeType = run['route_type'].toString();
    companyId = run['logistics_company_id'] is int ? run['logistics_company_id'] as int : int.tryParse('${run['logistics_company_id'] ?? ''}');
    phoneConfirmed = d['customer_phone_confirmed'] == true;
    load();
  }

  @override
  void dispose() {
    for (final controller in [phone, origin, weight, length, width, height, distance, duration, tracking, courierPhone, remarks, address]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    final d = widget.parcel ?? widget.delivery;
    try {
      final results = await Future.wait([widget.api.logisticsCompanies(), widget.api.sales()]);
      companies = results[0].whereType<Map>().map((x) => Map<String, dynamic>.from(x)).where((x) => x['is_active'] == true).toList();
      final ids = ((widget.parcel?['sale_ids'] ?? widget.delivery['sale_ids']) as List? ?? const []).toSet();
      final sales = results[1].whereType<Map>().map((x) => Map<String, dynamic>.from(x)).where((x) => ids.contains(x['id'])).toList();
      if (sales.isNotEmpty) {
        final latestPhone = '${sales.first['customer_phone'] ?? ''}'.trim();
        salePhoneAtLoad = latestPhone;
        final savedSalePhone = '${d['customer_sale_phone_snapshot'] ?? ''}'.trim();
        if (latestPhone.isNotEmpty && latestPhone != savedSalePhone) {
          phone.text = latestPhone;
          phoneConfirmed = false;
        } else if (phone.text.trim().isEmpty) {
          phone.text = latestPhone;
        }
        if (address.text.trim().isEmpty) address.text = '${sales.first['customer_address'] ?? ''}';
      }
      if (d['has_opened_photo'] == true) {
        try { openedBytes = parcelId == null ? await widget.api.deliveryPhoto(id, 'opened') : await widget.api.deliveryParcelPhoto(parcelId!, 'opened'); } catch (_) {}
      }
      if (d['has_sealed_photo'] == true) {
        try { sealedBytes = parcelId == null ? await widget.api.deliveryPhoto(id, 'sealed') : await widget.api.deliveryParcelPhoto(parcelId!, 'sealed'); } catch (_) {}
      }
      if (d['has_collage_photo'] == true) {
        try { collageBytes = parcelId == null ? await widget.api.deliveryPhoto(id, 'collage') : await widget.api.deliveryParcelPhoto(parcelId!, 'collage'); } catch (_) {}
      }
    } catch (e) {
      error = e.toString();
    }
    if (mounted) setState(() => loading = false);
  }

  void snack(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> addPhoto(String kind) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(child: Wrap(children: [
        ListTile(leading: const Icon(Icons.camera_alt_outlined), title: const Text('Take photo'), onTap: () => Navigator.pop(ctx, ImageSource.camera)),
        ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose from gallery'), onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
      ])),
    );
    if (source == null) return;
    try {
      final file = await picker.pickImage(source: source, imageQuality: 86, maxWidth: 2400, maxHeight: 2400);
      if (file == null) return;
      final sourceBytes = await file.readAsBytes();
      final decoded = img.decodeImage(sourceBytes);
      if (decoded == null) {
        snack('That file could not be read as an image. Choose a JPEG, PNG or WebP photo.');
        return;
      }
      final oriented = img.bakeOrientation(decoded);
      var uploadImage = oriented;
      if (uploadImage.width > 1800) {
        uploadImage = img.copyResize(uploadImage, width: 1800);
      }
      var compressed = img.encodeJpg(uploadImage, quality: 80);
      for (final quality in [72, 64, 56]) {
        if (compressed.length <= 3 * 1024 * 1024) break;
        compressed = img.encodeJpg(uploadImage, quality: quality);
      }
      if (compressed.length > 3 * 1024 * 1024) {
        uploadImage = img.copyResize(uploadImage, width: 1400);
        compressed = img.encodeJpg(uploadImage, quality: 60);
      }
      if (compressed.length > 4 * 1024 * 1024) {
        snack('This photo is too large to upload. Choose a smaller image.');
        return;
      }
      final bytes = Uint8List.fromList(compressed);
      setState(() => saving = true);
      if (parcelId == null) {
        await widget.api.uploadDeliveryPhoto(id, kind: kind, bytes: bytes, mimetype: 'image/jpeg');
      } else {
        await widget.api.uploadDeliveryParcelPhoto(parcelId!, kind: kind, bytes: bytes, mimetype: 'image/jpeg');
      }
      if (kind == 'opened') openedBytes = bytes; else sealedBytes = bytes;
      if (openedBytes != null && sealedBytes != null) {
        collageBytes = await widget.api.deliveryPhoto(id, 'collage');
      }
      setState(() => saving = false);
      snack(kind == 'opened' ? 'Opened-parcel photo saved.' : 'Sealed-parcel photo saved. The collage is ready.');
    } catch (e) {
      if (mounted) setState(() => saving = false);
      snack(e.toString());
    }
  }

  Future<void> openRouteEstimate() async {
    if (deliveryType == null || routeType == null) {
      snack('Choose the delivery method and destination route first.');
      return;
    }
    if (origin.text.trim().isEmpty || address.text.trim().isEmpty) {
      snack('Enter the handler origin and customer destination first.');
      return;
    }
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1', 'origin': origin.text.trim(), 'destination': address.text.trim(),
      'travelmode': deliveryType == 'intra_city_public_transport' ? 'transit' : 'driving',
    });
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      snack('Could not open the route planner.');
    }
  }

  Future<void> getQuote() async {
    if (routeType == null) { snack('Choose the destination route first.'); return; }
    if (companyId == null) { snack('Select a logistics company first.'); return; }
    final w = double.tryParse(weight.text.trim());
    final l = double.tryParse(length.text.trim());
    final wi = double.tryParse(width.text.trim());
    final h = double.tryParse(height.text.trim());
    if (w == null || l == null || wi == null || h == null) {
      snack('Enter actual weight and all three dimensions to calculate a courier estimate.');
      return;
    }
    try {
      final result = await widget.api.quoteLogisticsDelivery(companyId!, {
        'route_type': routeType!, 'weight_kg': w, 'length_cm': l, 'width_cm': wi, 'height_cm': h,
      });
      setState(() => quote = result);
    } catch (e) {
      snack(e.toString());
    }
  }

  Future<void> save() async {
    final parsedWeight = double.tryParse(weight.text.trim());
    final l = double.tryParse(length.text.trim());
    final wi = double.tryParse(width.text.trim());
    final h = double.tryParse(height.text.trim());
    final minutes = int.tryParse(duration.text.trim());
    final km = double.tryParse(distance.text.trim());
    if (deliveryType == null) { snack('Choose the delivery method.'); return; }
    if (routeType == null) { snack('Choose the destination route.'); return; }
    if (parsedWeight == null || parsedWeight <= 0 || l == null || wi == null || h == null || [l, wi, h].any((v) => v <= 0)) {
      snack('Enter a positive parcel weight and all three dimensions.');
      return;
    }
    if (phone.text.trim().isEmpty) { snack('Enter the customer delivery phone number.'); return; }
    if (!phoneConfirmed) { snack('Confirm with the customer that this is the correct delivery number.'); return; }
    if (minutes == null || minutes <= 0) { snack('Enter the estimated travel time in minutes before dispatch.'); return; }
    if (deliveryType == 'courier' && (companyId == null || tracking.text.trim().isEmpty)) {
      snack('Select the courier company and enter its tracking number.');
      return;
    }
    if (km != null && km <= 0) { snack('Route distance must be greater than zero.'); return; }

    setState(() => saving = true);
    try {
      final eta = DateTime.now().toUtc().add(Duration(minutes: minutes)).toIso8601String().split('.').first;
      final prepPayload = {
        'delivery_type': deliveryType!, 'route_type': routeType!,
        'logistics_company_id': deliveryType == 'courier' ? companyId : null,
        'courier_tracking_number': deliveryType == 'courier' ? tracking.text.trim() : null,
        'courier_phone': deliveryType == 'courier' ? null : courierPhone.text.trim(),
        'customer_contact_phone': phone.text.trim(),
        'customer_phone_confirmed': phoneConfirmed,
        'sale_phone_at_confirmation': salePhoneAtLoad,
        'handler_origin': origin.text.trim(),
        'delivery_address': address.text.trim(),
        'route_distance_km': km, 'route_duration_minutes': minutes,
        'expected_delivery_at': eta,
        'package_weight_kg': parsedWeight,
        'package_dimensions': '${l.toStringAsFixed(1)} × ${wi.toStringAsFixed(1)} × ${h.toStringAsFixed(1)} cm',
        'package_length_cm': l, 'package_width_cm': wi, 'package_height_cm': h,
        'remarks': remarks.text.trim(),
      };
      if (parcelId == null) {
        await widget.api.saveLabelData(id, {
          'package_weight_kg': parsedWeight, 'package_dimensions': prepPayload['package_dimensions'],
          'package_length_cm': l, 'package_width_cm': wi, 'package_height_cm': h, 'remarks': remarks.text.trim(),
        });
        await widget.api.saveDeliveryPreparation(id, prepPayload);
      } else {
        await widget.api.saveDeliveryParcelPreparation(id, parcelId!, prepPayload);
      }
      if (mounted) {
        setState(() => saving = false);
        snack('Parcel preparation details saved.');
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) setState(() => saving = false);
      snack(e.toString());
    }
  }


  Widget _photoCard(String title, String subtitle, String kind, Uint8List? bytes) {
    return Expanded(child: Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: saving ? null : () => addPhoto(kind),
        child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(aspectRatio: 1.25, child: bytes == null
              ? Container(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: const Center(child: Icon(Icons.add_a_photo_outlined, size: 34)))
              : Image.memory(bytes, fit: BoxFit.cover)),
          const SizedBox(height: 8),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w900)),
          Text(bytes == null ? subtitle : 'Photo saved • tap to replace', style: Theme.of(context).textTheme.bodySmall),
        ])),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final selectedCompany = companies.where((c) => c['id'] == companyId).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Prepare parcel')),
      body: loading ? const Center(child: CircularProgressIndicator()) : ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          if (error != null) Card(color: Theme.of(context).colorScheme.errorContainer, child: Padding(padding: const EdgeInsets.all(12), child: Text(error!))),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerLow, borderRadius: BorderRadius.circular(18)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('PARCEL DOCUMENTATION', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
              const SizedBox(height: 6),
              Text('Delivery #$id', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              const Text('Record the packed parcel, verify the customer contact and prepare dispatch details.'),
            ]),
          ),
          const SizedBox(height: 14),
          const Text('1. Parcel photographs', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _photoCard('Opened parcel', 'Show all contents before sealing', 'opened', openedBytes),
            const SizedBox(width: 8),
            _photoCard('Sealed parcel', 'Show the final sealed carton', 'sealed', sealedBytes),
          ]),
          if (collageBytes != null) ...[
            const SizedBox(height: 8),
            const Text('Customer collage preview', style: TextStyle(fontWeight: FontWeight.w800)),
            ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(collageBytes!, fit: BoxFit.contain)),
          ],
          const SizedBox(height: 18),
          const Text('2. Delivery method & route', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey(deliveryType),
            initialValue: deliveryType,
            decoration: const InputDecoration(labelText: 'Choose delivery method', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 'interstate_transport', child: Text('Interstate transport')),
              DropdownMenuItem(value: 'intra_city_public_transport', child: Text('Intra-city public transport')),
              DropdownMenuItem(value: 'courier', child: Text('Courier / logistics company')),
            ],
            onChanged: (v) => setState(() {
              deliveryType = v ?? deliveryType;
              routeType = v == 'interstate_transport' ? 'interstate' : v == 'intra_city_public_transport' ? 'intra_city' : routeType;
              quote = null;
            }),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey(routeType),
            initialValue: routeType,
            decoration: const InputDecoration(labelText: 'Choose destination route', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 'interstate', child: Text('Outside handler state (interstate)')),
              DropdownMenuItem(value: 'intra_city', child: Text('Within handler city')),
            ],
            onChanged: (v) => setState(() { routeType = v ?? routeType; quote = null; }),
          ),
          if (deliveryType == 'courier') ...[
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              key: ValueKey(companyId),
              initialValue: selectedCompany.isEmpty ? null : companyId,
              decoration: const InputDecoration(labelText: 'Logistics company', border: OutlineInputBorder()),
              items: companies.map((c) => DropdownMenuItem<int>(value: c['id'] as int, child: Text('${c['name']}'))).toList(),
              onChanged: (v) => setState(() { companyId = v; quote = null; }),
            ),
            const SizedBox(height: 10),
            TextField(controller: tracking, decoration: const InputDecoration(labelText: 'Courier tracking number', border: OutlineInputBorder())),
          ],          if (deliveryType != 'courier') ...[
            const SizedBox(height: 10),
            TextField(controller: courierPhone, keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Public transport courier phone (optional)', border: OutlineInputBorder())),
          ],

          const SizedBox(height: 10),
          TextField(controller: origin, decoration: const InputDecoration(labelText: 'Handler dispatch location', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          TextField(controller: address, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Customer destination', border: OutlineInputBorder())),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: openRouteEstimate, icon: const Icon(Icons.map_outlined), label: const Text('Open online route & ETA estimate'))),
          const SizedBox(height: 10),
          const Text('3. Parcel weight & dimensions', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          TextField(controller: weight, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() => quote = null), decoration: const InputDecoration(labelText: 'Actual packed weight (kg)', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: TextField(controller: length, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() => quote = null), decoration: const InputDecoration(labelText: 'Length (cm)', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: width, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() => quote = null), decoration: const InputDecoration(labelText: 'Width (cm)', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: height, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() => quote = null), decoration: const InputDecoration(labelText: 'Height (cm)', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 10),
          TextField(controller: remarks, maxLines: 2, decoration: const InputDecoration(labelText: 'Parcel remarks (optional)', border: OutlineInputBorder())),
          if (deliveryType == 'courier') ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(onPressed: getQuote, icon: const Icon(Icons.calculate_outlined), label: const Text('Calculate courier charge')),
            if (quote != null) Card(color: Theme.of(context).colorScheme.secondaryContainer, child: ListTile(
              title: Text('Estimated courier charge: ₦${(quote!['estimated_charge'] as num).toStringAsFixed(2)}'),
              subtitle: Text('Chargeable weight: ${quote!['chargeable_weight_kg']} kg • Volumetric weight: ${quote!['volumetric_weight_kg']} kg'),
            )),
          ],
          const SizedBox(height: 18),
          const Text('4. Customer contact confirmation', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            onChanged: (_) => setState(() => phoneConfirmed = false),
            decoration: const InputDecoration(labelText: 'Number to contact for delivery', border: OutlineInputBorder()),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: phoneConfirmed,
            onChanged: (v) => setState(() => phoneConfirmed = v == true),
            title: const Text('I have confirmed with the customer that this number should be used for delivery.'),
            subtitle: const Text('If the sale phone number was changed, the latest number is prefilled and must still be confirmed.'),
            controlAffinity: ListTileControlAffinity.leading,
          ),
          const SizedBox(height: 10),
          const Text('5. Route estimate', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: distance, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Distance (km)', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: duration, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Travel time (minutes)', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 6),
          const Text('Use the online route estimate as a guide. Enter the provider schedule or actual tracking ETA when available; traffic and handover delays can change arrival time.', style: TextStyle(fontSize: 12)),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: saving ? null : save,
            icon: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save_outlined),
            label: Text(saving ? 'Saving…' : 'Save parcel preparation'),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
