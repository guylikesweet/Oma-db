import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/sync_repository.dart';
import 'delivery_preparation_page.dart';

class DeliveryDetailPage extends StatefulWidget {
  const DeliveryDetailPage({
    super.key,
    required this.api,
    required this.repo,
    required this.delivery,
  });

  final ApiClient api;
  final SyncRepository repo;
  final Map<String, dynamic> delivery;

  @override
  State<DeliveryDetailPage> createState() =>
      _DeliveryDetailPageState();
}

class _DeliveryDetailPageState
    extends State<DeliveryDetailPage> {
  late Map<String, dynamic> delivery;
  List<Map<String, dynamic>> sales = [];
  bool loading = true;
  String? error;
  bool sharingDispatchNotice = false;
  bool updatingStatus = false;
  static const MethodChannel _whatsAppChannel = MethodChannel('com.omagroup.salesapp/whatsapp');

  int get id => delivery['id'] as int;

  @override
  void initState() {
    super.initState();
    delivery = Map<String, dynamic>.from(widget.delivery);
    load();
  }

  Future<void> load() async {
    try {
      final results = await Future.wait([
        widget.api.deliveries(),
        widget.api.sales(),
      ]);

      final fresh = results[0]
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where((d) => d['id'] == id);
      if (fresh.isNotEmpty) delivery = fresh.first;

      final ids = ((delivery['sale_ids'] as List?) ?? []).toSet();
      sales = results[1]
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where((s) => ids.contains(s['id']))
          .toList();
      error = null;
    } catch (e) {
      final cachedDeliveries = await widget.repo.local.cachedDeliveries();
      final saved = cachedDeliveries.where((row) => row['id'] == id);
      if (saved.isNotEmpty) delivery = saved.first;
      final cachedSales = await widget.repo.local.cachedSales();
      final ids = ((delivery['sale_ids'] as List?) ?? []).toSet();
      sales = cachedSales.where((sale) => ids.contains(sale['id']))
          .map((sale) => Map<String, dynamic>.from(sale)).toList();
      error = sales.isNotEmpty || saved.isNotEmpty
          ? 'Offline view — showing saved parcel and order information. Updates require internet.'
          : userFacingError(e);
    }

    if (mounted) setState(() => loading = false);
  }

  void _snack(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(userFacingError(e))),
    );
  }

  Future<void> setStatus(String status) async {
    final courierName = TextEditingController(text: delivery['courier_name']?.toString() ?? '');
    final courierPhone = TextEditingController(text: delivery['courier_phone']?.toString() ?? '');
    final recipientName = TextEditingController(text: delivery['recipient_name']?.toString() ?? '');
    final proofReference = TextEditingController(text: delivery['proof_reference']?.toString() ?? '');
    final failureReason = TextEditingController(text: delivery['failure_reason']?.toString() ?? '');
    final needsDetails = status == 'Out for Delivery' || status == 'Delivered' || status == 'Return in Progress';
    Map<String, dynamic> fields = {};
    if (needsDetails) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(status == 'Out for Delivery'
              ? 'Dispatch hand-off'
              : status == 'Delivered' ? 'Delivery confirmation' : 'Start return'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (status == 'Out for Delivery') ...[
              TextField(controller: courierName, decoration: const InputDecoration(labelText: 'Courier / rider name')),
              const SizedBox(height: 10),
              TextField(controller: courierPhone, keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Courier phone')),
            ],
            if (status == 'Delivered') ...[
              TextField(controller: recipientName, decoration: const InputDecoration(labelText: 'Received by')),
              const SizedBox(height: 10),
              TextField(controller: proofReference, decoration: const InputDecoration(labelText: 'Proof reference / OTP / photo reference')),
            ],
            if (status == 'Return in Progress')
              TextField(controller: failureReason, maxLines: 3,
                decoration: const InputDecoration(labelText: 'Reason for return')),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Continue')),
          ],
        ),
      );
      if (ok != true) return;
      fields = {
        if (status == 'Out for Delivery') 'courier_name': courierName.text.trim(),
        if (status == 'Out for Delivery') 'courier_phone': courierPhone.text.trim(),
        if (status == 'Delivered') 'recipient_name': recipientName.text.trim(),
        if (status == 'Delivered') 'proof_reference': proofReference.text.trim(),
        if (status == 'Return in Progress') 'failure_reason': failureReason.text.trim(),
      };
    }
    if (updatingStatus) return;
    setState(() => updatingStatus = true);
    try {
      // Dispatch, delivery and return transitions are safety-critical and
      // require immediate server validation. Do not hide a rejection inside
      // the background offline queue.
      await widget.api.updateDeliveryStatus(id, {'status': status, ...fields});
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Delivery status updated: $status.')),
        );
      }
    } catch (e) {
      _snack(e);
    } finally {
      if (mounted) setState(() => updatingStatus = false);
    }
  }

  bool get _hasPackageDetails =>
      delivery['package_weight_kg'] != null &&
      '${delivery['package_dimensions'] ?? ''}'.trim().isNotEmpty;

  /// Weight + dimensions are required before a label can be generated
  /// (same rule as the website). Returns true once they are saved.
  Future<bool> enterPackageDetails() async {
    final weight = TextEditingController(
      text: delivery['package_weight_kg'] == null
          ? ''
          : '${delivery['package_weight_kg']}',
    );
    final dimensions = TextEditingController(
      text: '${delivery['package_dimensions'] ?? ''}',
    );
    final remarks = TextEditingController(
      text: '${delivery['remarks'] ?? ''}',
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Package weight & dimensions'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: weight,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Weight (kg)',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: dimensions,
                decoration: const InputDecoration(
                  labelText: 'Dimensions',
                  hintText: 'e.g. 30 x 20 x 15 cm',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: remarks,
                decoration: const InputDecoration(
                  labelText: 'Remarks (optional)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (ok != true) return false;

    final parsedWeight = double.tryParse(weight.text.trim());
    if (parsedWeight == null || parsedWeight <= 0) {
      _snack('Enter a valid package weight (greater than 0).');
      return false;
    }
    if (dimensions.text.trim().isEmpty) {
      _snack('Enter the package dimensions.');
      return false;
    }

    try {
      await widget.api.saveLabelData(id, {
        'package_weight_kg': parsedWeight,
        'package_dimensions': dimensions.text.trim(),
        'remarks': remarks.text.trim(),
      });
      await load();
      return true;
    } catch (e) {
      _snack(e);
      return false;
    }
  }

  Future<void> openPreparation() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => DeliveryPreparationPage(api: widget.api, delivery: delivery),
      ),
    );
    if (saved == true) await load();
  }


  Future<void> openParcelPreparation(Map<String, dynamic> parcel) async {
    final saved = await Navigator.push<bool>(context, MaterialPageRoute(
      builder: (_) => DeliveryPreparationPage(api: widget.api, delivery: delivery, parcel: parcel),
    ));
    if (saved == true) await load();
  }

  Future<void> updateParcelStatus(Map<String, dynamic> parcel, String status) async {
    final recipient = TextEditingController(text: parcel['recipient_name']?.toString() ?? '');
    final proof = TextEditingController(text: parcel['proof_reference']?.toString() ?? '');
    final reason = TextEditingController(text: parcel['failure_reason']?.toString() ?? '');
    final needsProof = status == 'Delivered';
    final needsReason = status == 'Return in Progress';
    if (needsProof || needsReason) {
      final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: Text(needsProof ? 'Confirm this customer’s delivery' : 'Start this customer’s return'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (needsProof) TextField(controller: recipient, decoration: const InputDecoration(labelText: 'Received by')),
          if (needsProof) TextField(controller: proof, decoration: const InputDecoration(labelText: 'Proof reference / OTP')),
          if (needsReason) TextField(controller: reason, maxLines: 3, decoration: const InputDecoration(labelText: 'Reason for return')),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continue'))],
      ));
      if (ok != true) return;
    }
    try {
      await widget.api.updateDeliveryParcelStatus(id, parcel['id'] as int, {
        'status': status,
        if (needsProof) 'recipient_name': recipient.text.trim(),
        if (needsProof) 'proof_reference': proof.text.trim(),
        if (needsReason) 'failure_reason': reason.text.trim(),
      });
      await load();
    } catch (e) { _snack(e); }
  }


  Future<void> reconfirmParcelPhone(Map<String, dynamic> parcel) async {
    final phone = TextEditingController(text: '${parcel['customer_phone'] ?? ''}');
    final salePhones = ((parcel['sale_phones'] as List?) ?? const [])
        .map((value) => value.toString().trim()).where((value) => value.isNotEmpty).toList();
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Reconfirm customer phone'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Contact the customer and enter the number they confirm.'),
        const SizedBox(height: 12),
        TextField(controller: phone, keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Confirmed phone number')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm number')),
      ],
    ));
    if (confirmed != true) return;
    try {
      await widget.api.reconfirmDeliveryParcelPhone(parcel['id'] as int, {
        'customer_contact_phone': phone.text.trim(),
        'customer_phone_confirmed': true,
        'sale_phone_at_confirmation': salePhones.isNotEmpty ? salePhones.first : '',
      });
      await load();
      _snack('Customer phone reconfirmed.');
    } catch (e) { _snack(e); }
  }

  Future<void> shareParcelNotice(Map<String, dynamic> parcel) async {
    final parcelId = parcel['id'] as int;
    int? notificationId;
    try {
      final notice = await widget.api.deliveryParcelNotification(parcelId);
      notificationId = notice['notification_id'] as int?;
      final bytes = await widget.api.deliveryParcelPhoto(parcelId, 'collage');
      final phone = (notice['phone'] ?? parcel['customer_phone'] ?? '').toString();
      final message = (notice['message'] ?? 'Your parcel is on its way.').toString();
      if (!kIsWeb) {
        final sent = await _whatsAppChannel.invokeMethod<bool>('sendImageToWhatsApp', <String, dynamic>{
          'phone': phone, 'message': message, 'image': bytes,
          'fileName': 'OmaSales-parcel-$parcelId-collage.jpg',
        });
        if (sent != true) throw StateError('WhatsApp could not open this customer’s confirmed chat.');
      } else {
        await Share.shareXFiles([XFile.fromData(bytes, mimeType: 'image/jpeg', name: 'OmaSales-parcel-$parcelId-collage.jpg')],
          text: message, subject: 'OmaSales delivery update');
      }
      if (notificationId != null) {
        await widget.api.recordDeliveryNotificationResult(notificationId, 'opened');
      }
      await load();
    } catch (e) {
      if (notificationId != null) {
        try { await widget.api.recordDeliveryNotificationResult(notificationId, 'failed', error: e.toString()); } catch (_) {}
      }
      _snack(e);
    }
  }


  Future<void> printParcelLabel(Map<String, dynamic> parcel) async {
    try {
      final bytes = await widget.api.deliveryParcelLabelPdf(parcel['id'] as int);
      await Printing.layoutPdf(name: 'parcel-label-${parcel['id']}.pdf', onLayout: (_) async => bytes);
    } catch (e) { _snack(e); }
  }

  Future<void> shareParcelLabel(Map<String, dynamic> parcel) async {
    try {
      final bytes = await widget.api.deliveryParcelLabelPdf(parcel['id'] as int);
      await Share.shareXFiles([XFile.fromData(bytes, mimeType: 'application/pdf', name: 'parcel-label-${parcel['id']}.pdf')],
        text: 'Customer parcel delivery label');
    } catch (e) { _snack(e); }
  }

  Widget _parcelCard(Map<String, dynamic> parcel) {
    final parcelStatus = '${parcel['status'] ?? 'Pending'}';
    final saleNumbers = ((parcel['sales_numbers'] as List?) ?? const []).join(', ');
    final canPrepare = parcelStatus == 'Pending';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${parcel['customer_name'] ?? 'Customer'}',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
            Chip(label: Text(parcelStatus)),
          ]),
          _kv('Sales number', saleNumbers),
          _kv('Sale type', ((parcel['sale_types'] as List?) ?? const []).map((value) => value == 'stock' ? 'Stock' : 'Preorder').toSet().join(' + ')),
          _kv('Phone', '${parcel['customer_phone'] ?? 'Not recorded'}'),
          _kv('Phone confirmed', parcel['customer_phone_confirmed'] == true ? 'Confirmed' : 'Not confirmed'),
          _kv('Address', '${parcel['delivery_address'] ?? ''}'),
          _kv('Weight', parcel['package_weight_kg'] == null ? '' : '${parcel['package_weight_kg']} kg'),
          _kv('Dimensions', '${parcel['package_dimensions'] ?? ''}'),
          _kv('Tracking number', '${parcel['courier_tracking_number'] ?? ''}'),
          _kv('Expected delivery', _dt(parcel['expected_delivery_at'])),
          if (((parcel['status_history'] as List?) ?? const []).isNotEmpty) ...[
            const SizedBox(height: 6),
            const Text('Parcel status history', style: TextStyle(fontWeight: FontWeight.w800)),
            ...((parcel['status_history'] as List).whereType<Map>().map((event) {
              final item = Map<String, dynamic>.from(event);
              return ListTile(dense: true, contentPadding: EdgeInsets.zero,
                title: Text('${item['from_status'] ?? 'Created'} → ${item['to_status'] ?? ''}'),
                subtitle: Text([_dt(item['changed_at']), if ((item['note'] ?? '').toString().isNotEmpty) item['note'].toString()].join(' • ')));
            })),
          ],
          if (((parcel['notifications'] as List?) ?? const []).isNotEmpty)
            _kv('WhatsApp attempts', ((parcel['notifications'] as List).map((n) => '${n['status']} #${n['attempt_number']}').join(', '))),
          Wrap(spacing: 8, runSpacing: 6, children: [
            OutlinedButton.icon(onPressed: canPrepare ? () => openParcelPreparation(parcel) : null,
              icon: const Icon(Icons.inventory_2_outlined), label: const Text('Prepare parcel')),
            OutlinedButton.icon(onPressed: parcel['package_weight_kg'] != null ? () => printParcelLabel(parcel) : null,
              icon: const Icon(Icons.print_outlined), label: const Text('Print label')),
            OutlinedButton.icon(onPressed: parcel['package_weight_kg'] != null ? () => shareParcelLabel(parcel) : null,
              icon: const Icon(Icons.share_outlined), label: const Text('Share label')),
            if (parcelStatus == 'Pending')
              FilledButton.tonal(onPressed: () => updateParcelStatus(parcel, 'Out for Delivery'), child: const Text('Dispatch')),
            if (parcelStatus == 'Out for Delivery')
              FilledButton(onPressed: () => updateParcelStatus(parcel, 'Delivered'), child: const Text('Mark delivered')),
            if (parcelStatus == 'Delivered' && parcel['return_eligible'] == true)
              OutlinedButton(onPressed: () => updateParcelStatus(parcel, 'Return in Progress'), child: const Text('Start return')),
            if (parcelStatus == 'Return in Progress')
              OutlinedButton(onPressed: () => updateParcelStatus(parcel, 'Returned'), child: const Text('Confirm returned')),
            if (parcelStatus == 'Out for Delivery') ...[
              OutlinedButton.icon(onPressed: () => reconfirmParcelPhone(parcel),
                icon: const Icon(Icons.phone_android), label: const Text('Reconfirm phone')),
              OutlinedButton.icon(onPressed: () => shareParcelNotice(parcel),
                icon: const Icon(Icons.chat), label: const Text('WhatsApp customer')),
            ],
          ]),
        ]),
      ),
    );
  }

  Future<void> shareDispatchNotice() async {
    if (sharingDispatchNotice) return;
    setState(() => sharingDispatchNotice = true);
    try {
      final notice = await widget.api.deliveryNotification(id);
      final bytes = await widget.api.deliveryPhoto(id, 'collage');
      if (bytes.isEmpty) {
        throw StateError('The parcel collage is empty. Reopen parcel preparation and verify both photos.');
      }
      final phone = (notice['phone'] ?? delivery['customer_contact_phone'] ?? '').toString();
      final message = (notice['message'] ?? 'Your parcel is on its way.').toString();
      if (!kIsWeb) {
        final sentToWhatsApp = await _whatsAppChannel.invokeMethod<bool>(
          'sendImageToWhatsApp',
          <String, dynamic>{
            'phone': phone,
            'message': message,
            'image': bytes,
            'fileName': 'OmaSales-parcel-$id-collage.jpg',
          },
        );
        if (sentToWhatsApp != true) {
          throw StateError('WhatsApp could not open the confirmed customer chat. Check that WhatsApp is installed and the number is valid.');
        }
      } else {
        await Share.shareXFiles(
          [XFile.fromData(bytes, mimeType: 'image/jpeg', name: 'OmaSales-parcel-$id-collage.jpg')],
          text: message,
          subject: 'OmaSales delivery update',
        );
      }
    } catch (e) {
      _snack(e);
    } finally {
      if (mounted) setState(() => sharingDispatchNotice = false);
    }
  }

  Future<void> printLabel() async {
    if (!_hasPackageDetails && !await enterPackageDetails()) return;
    try {
      final Uint8List bytes = await widget.api.labelPdf(id);
      await Printing.layoutPdf(
        name: 'label-$id.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (e) {
      _snack(e);
    }
  }

  Future<void> shareLabel() async {
    if (!_hasPackageDetails && !await enterPackageDetails()) return;
    try {
      final Uint8List bytes = await widget.api.labelPdf(id);
      await Share.shareXFiles(
        [
          XFile.fromData(
            bytes,
            mimeType: 'application/pdf',
            name: 'label-$id.pdf',
          ),
        ],
        text: 'Delivery label #$id',
      );
    } catch (e) {
      _snack(e);
    }
  }

  String _dt(dynamic v) => v == null
      ? '—'
      : '$v'.replaceFirst('T', ' ').split('.').first;

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 130,
              child: Text(
                k,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Expanded(child: Text(v.isEmpty ? '—' : v)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final status = '${delivery['status'] ?? ''}';
    final hasParcels = ((delivery['parcels'] as List?) ?? const []).isNotEmpty;

    return Scaffold(
      appBar: AppBar(title: Text('Delivery #$id')),
      body: loading
          ? const Center(child: BrandLoader())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Material(
                        color: Theme.of(context).colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(14),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(children: [
                            Icon(Icons.warning_amber_rounded,
                              color: Theme.of(context).colorScheme.onErrorContainer),
                            const SizedBox(width: 9),
                            Expanded(child: Text(error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onErrorContainer))),
                          ]),
                        ),
                      ),
                    ),
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 17),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF062F24), Color(0xFF087653), Color(0xFF0B5941)],
                      ),
                      borderRadius: BorderRadius.all(Radius.circular(23)),
                    ),
                    child: Row(children: [
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('LAST-MILE / DELIVERY RECORD',
                            style: TextStyle(color: Color(0xFFBCE8D5),
                              fontSize: 9, fontWeight: FontWeight.w900,
                              letterSpacing: 1.15)),
                          const SizedBox(height: 8),
                          Text('Delivery #$id',
                            style: const TextStyle(color: Colors.white,
                              fontSize: 23, fontWeight: FontWeight.w900,
                              letterSpacing: -.6)),
                          const SizedBox(height: 5),
                          Text('A clear view of this parcel’s dispatch and handover.',
                            style: TextStyle(color: Colors.white.withValues(alpha: .78),
                              fontSize: 11, height: 1.4)),
                        ],
                      )),
                      const SizedBox(width: 10),
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF8A62).withValues(alpha: .18),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(Icons.local_shipping_rounded,
                          color: Color(0xFFFFA17B), size: 26),
                      ),
                    ]),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      Chip(label: Text(status)),
                      if (delivery['is_consolidated'] == true)
                        Chip(
                          label: Text(
                            'Consolidated'
                            ' (${delivery['consolidation_type'] ?? ''})',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _kv('Method', '${delivery['method'] ?? ''}'),
                  if (!hasParcels) _kv(
                    'Delivery address',
                    '${delivery['delivery_address'] ?? ''}',
                  ),
                  _kv('Created', _dt(delivery['created_at'])),
                  _kv('Shipped', _dt(delivery['shipped_at'])),
                  _kv(
                    'Delivered at',
                    _dt(delivery['delivered_at']),
                  ),
                  _kv('Notes', '${delivery['notes'] ?? ''}'),
                  _kv('Courier', '${delivery['courier_name'] ?? ''}'),
                  _kv('Courier phone', '${delivery['courier_phone'] ?? ''}'),
                  if (!hasParcels) _kv('Tracking number', '${delivery['courier_tracking_number'] ?? ''}'),
                  _kv('Courier estimate', delivery['courier_estimated_charge'] == null ? '' : '₦${(delivery['courier_estimated_charge'] as num).toStringAsFixed(2)}'),
                  _kv('Chargeable weight', delivery['courier_chargeable_weight_kg'] == null ? '' : '${delivery['courier_chargeable_weight_kg']} kg'),
                  if (!hasParcels) _kv('Customer contact confirmed', delivery['customer_phone_confirmed'] == true ? '${delivery['customer_contact_phone'] ?? ''} • Confirmed' : 'Not confirmed'),
                  if (!hasParcels) _kv('Expected delivery', _dt(delivery['expected_delivery_at'])),
                  _kv('Route distance', delivery['route_distance_km'] == null ? '' : '${delivery['route_distance_km']} km'),
                  _kv('Received by', '${delivery['recipient_name'] ?? ''}'),
                  _kv('Proof reference', '${delivery['proof_reference'] ?? ''}'),
                  _kv('Return / failure reason', '${delivery['failure_reason'] ?? ''}'),
                  _kv('Returned at', _dt(delivery['returned_at'])),
                  const SizedBox(height: 14),
                  Text('Customer parcels (${((delivery['parcels'] as List?) ?? const []).length})',
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                  const SizedBox(height: 8),
                  ...(((delivery['parcels'] as List?) ?? const [])
                    .whereType<Map>().map((p) => _parcelCard(Map<String, dynamic>.from(p)))),
                  const SizedBox(height: 10),
                  const Text('Delivery history', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                  const SizedBox(height: 6),
                  ...((delivery['status_history'] as List?) ?? const []).map((event) {
                    final item = Map<String, dynamic>.from(event as Map);
                    final from = item['from_status']?.toString() ?? 'Created';
                    final to = item['to_status']?.toString() ?? '';
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history_rounded),
                      title: Text(from + ' → ' + to, style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text([
                        _dt(item['changed_at']),
                        if ((item['changed_by']?.toString() ?? '').isNotEmpty) item['changed_by'].toString(),
                        if ((item['note']?.toString() ?? '').isNotEmpty) item['note'].toString(),
                      ].join(' • ')),
                    );
                  }),
                  if (delivery['package_weight_kg'] != null)
                    _kv(
                      'Package weight',
                      '${delivery['package_weight_kg']} kg',
                    ),
                  if (delivery['package_dimensions'] != null)
                    _kv(
                      'Dimensions',
                      '${delivery['package_dimensions']}',
                    ),
                  if (delivery['remarks'] != null)
                    _kv('Remarks', '${delivery['remarks']}'),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: !hasParcels && status == 'Pending' && !updatingStatus
                            ? () => setStatus('Out for Delivery')
                            : null,
                        icon: updatingStatus && status == 'Pending'
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.local_shipping_outlined),
                        label: Text(updatingStatus && status == 'Pending' ? 'Updating dispatch…' : 'Mark out for delivery'),
                      ),
                      FilledButton(
                        onPressed: !hasParcels && status == 'Out for Delivery' && !updatingStatus
                            ? () => setStatus('Delivered')
                            : null,
                        child: const Text('Mark delivered'),
                      ),
                      OutlinedButton(
                        onPressed: !hasParcels && status == 'Delivered' && delivery['return_eligible'] == true && !updatingStatus
                            ? () => setStatus('Return in Progress')
                            : null,
                        child: Text(status == 'Delivered' && delivery['return_eligible'] != true ? 'Return window expired' : 'Start return'),
                      ),
                      OutlinedButton(
                        onPressed: !hasParcels && status == 'Return in Progress' && !updatingStatus
                            ? () => setStatus('Returned')
                            : null,
                        child: const Text('Confirm parcel returned'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: !hasParcels && status == 'Pending' ? openPreparation : null,
                        icon: const Icon(Icons.inventory_2_outlined),
                        label: Text(status == 'Pending' ? 'Parcel preparation' : 'Preparation locked'),
                      ),
                      FilledButton.icon(
                        onPressed: !hasParcels && status == 'Out for Delivery' && !sharingDispatchNotice
                            ? shareDispatchNotice
                            : null,
                        icon: sharingDispatchNotice
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.chat_rounded),
                        label: Text(
                          sharingDispatchNotice
                              ? 'Preparing WhatsApp message…'
                              : status == 'Out for Delivery'
                                  ? 'Send delivery update on WhatsApp'
                                  : 'WhatsApp update available after dispatch',
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: !hasParcels && status == 'Pending' ? enterPackageDetails : null,
                        icon: const Icon(Icons.scale),
                        label: Text(
                          _hasPackageDetails
                              ? 'Edit weight & dimensions'
                              : 'Enter weight & dimensions',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: hasParcels ? null : printLabel,
                        icon: const Icon(Icons.print),
                        label: const Text('Print label'),
                      ),
                      OutlinedButton.icon(
                        onPressed: hasParcels ? null : shareLabel,
                        icon: const Icon(Icons.download),
                        label: const Text('Download / share'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Sales in this parcel (${sales.length})',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (sales.isEmpty)
                    const Text('No sales found for this delivery.'),
                  ...sales.map((sale) {
                    final items =
                        (sale['items'] as List?) ?? const [];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${sale['order_id'] ?? sale['id']}'
                              ' • ${sale['customer_name'] ?? ''}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              '${sale['customer_phone'] ?? ''}'
                              ' • ${sale['customer_state'] ?? ''}',
                            ),
                            const Divider(),
                            ...items.whereType<Map>().map(
                                  (item) => Padding(
                                    padding:
                                        const EdgeInsets.symmetric(
                                      vertical: 2,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${item['product_name'] ?? item['product_id']}'
                                            '${(item['variant_note'] ?? '').toString().isEmpty ? '' : ' (${item['variant_note']})'}',
                                          ),
                                        ),
                                        Text('× ${item['qty']}'),
                                      ],
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
  }
}

