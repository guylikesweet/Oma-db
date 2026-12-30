import 'package:flutter/material.dart';

/// Offline-only calculator with separate product-pricing and parcel-freight sections.
class ShippingCostCalculatorPage extends StatefulWidget {
  const ShippingCostCalculatorPage({super.key});
  @override
  State<ShippingCostCalculatorPage> createState() => _ShippingCostCalculatorPageState();
}

class _ShippingCostCalculatorPageState extends State<ShippingCostCalculatorPage> {
  final _naira = TextEditingController(), _yuanPaid = TextEditingController();
  final _orderYuan = TextEditingController(), _units = TextEditingController();
  final _bill = TextEditingController(), _shipmentKg = TextEditingController();
  final _cartonKg = TextEditingController(), _parcelCount = TextEditingController();
  final _parcelKg = TextEditingController(), _parcelUnits = TextEditingController();
  final _usdPerKg = TextEditingController(), _packingUsd = TextEditingController();
  final _clearingPerKg = TextEditingController(), _usdNaira = TextEditingController();
  final _productWeight = TextEditingController();
  double? _rate, _orderNaira, _unitYuan, _unitNaira;
  double? _freightRate, _cartonShare, _chargeableKg, _parcelCost, _unitFreight;
  double? _productUsd, _packingNaira, _clearingNaira, _importTotalNaira;
  String? _priceError, _freightError, _importError;

  @override
  void dispose() {
    for (final c in [_naira,_yuanPaid,_orderYuan,_units,_bill,_shipmentKg,_cartonKg,_parcelCount,_parcelKg,_parcelUnits,_usdPerKg,_packingUsd,_clearingPerKg,_usdNaira,_productWeight]) { c.dispose(); }
    super.dispose();
  }

  double _num(TextEditingController c, String label) {
    final n = double.tryParse(c.text.trim().replaceAll(',', ''));
    if (n == null || !n.isFinite) throw FormatException('Enter a valid $label.');
    return n;
  }
  int _whole(TextEditingController c, String label) {
    final n = _num(c,label);
    if (n <= 0 || n != n.roundToDouble()) throw FormatException('$label must be a whole number greater than zero.');
    return n.toInt();
  }
  void _clearOrderResult() { _orderNaira=null; _unitYuan=null; _unitNaira=null; }

  void _calculateRate() {
    FocusScope.of(context).unfocus();
    try {
      final n=_num(_naira,'naira debited'), y=_num(_yuanPaid,'yuan paid');
      if (n<=0 || y<=0) throw const FormatException('Both transaction amounts must be greater than zero.');
      setState(() { _rate=n/y; _clearOrderResult(); _priceError=null; });
    } on FormatException catch(e) { setState(()=>_priceError=e.message); }
  }
  void _calculateOrder() {
    FocusScope.of(context).unfocus();
    try {
      if (_rate==null) throw const FormatException('Calculate the transaction rate first.');
      final price=_num(_orderYuan,'order price in yuan'), count=_whole(_units,'number of units');
      if(price<0) throw const FormatException('Order price cannot be negative.');
      setState(() {
        _orderNaira=price*_rate!; _unitYuan=price/count;
        _unitNaira=price*_rate!/count; _priceError=null;
      });
    } on FormatException catch(e) { setState(()=>_priceError=e.message); }
  }
  void _clearOrder() {
    setState(() { _orderYuan.clear(); _units.clear(); _clearOrderResult(); _priceError=null; });
  }
  void _calculateParcel() {
    FocusScope.of(context).unfocus();
    try {
      final bill=_num(_bill,'shipment bill'), total=_num(_shipmentKg,'total shipment weight');
      final carton=_num(_cartonKg,'carton weight'), count=_whole(_parcelCount,'number of parcels');
      final actual=_num(_parcelKg,'parcel weight');
      if(bill<0 || total<=0 || carton<0 || actual<0) throw const FormatException('Bill and weights must be non-negative; shipment weight must be greater than zero.');
      if(carton>total) throw const FormatException('Carton weight cannot exceed total shipment weight.');
      final unitText=_parcelUnits.text.trim();
      final units=unitText.isEmpty ? null : _whole(_parcelUnits,'number of units');
      final share=carton/count, chargeable=actual+share, rate=bill/total, cost=chargeable*rate;
      setState(() {
        _freightRate=rate; _cartonShare=share; _chargeableKg=chargeable;
        _parcelCost=cost; _unitFreight=units==null?null:cost/units; _freightError=null;
      });
    } on FormatException catch(e) { setState(()=>_freightError=e.message); }
  }
  void _calculateImportCost() {
    FocusScope.of(context).unfocus();
    try {
      final ratePerKg = _num(_usdPerKg, 'rate per kg in dollars');
      final packingFee = _num(_packingUsd, 'fixed packing fee in dollars');
      final clearingPerKg = _num(_clearingPerKg, 'clearing fee per kg in naira');
      final exchangeRate = _num(_usdNaira, 'dollar-to-naira exchange rate');
      final weight = _num(_productWeight, 'product weight in kg');
      if (ratePerKg < 0 || packingFee < 0 || clearingPerKg < 0 ||
          exchangeRate <= 0 || weight <= 0) {
        throw const FormatException(
          'Fees and rate per kg cannot be negative; exchange rate and product weight must be greater than zero.',
        );
      }
      final productUsd = ratePerKg * weight;
      final packingNaira = packingFee * exchangeRate;
      final clearingNaira = clearingPerKg * weight;
      final total = ((productUsd + packingFee) * exchangeRate) + clearingNaira;
      setState(() {
        _productUsd = productUsd;
        _packingNaira = packingNaira;
        _clearingNaira = clearingNaira;
        _importTotalNaira = total;
        _importError = null;
      });
    } on FormatException catch (e) {
      setState(() {
        _productUsd = null;
        _packingNaira = null;
        _clearingNaira = null;
        _importTotalNaira = null;
        _importError = e.message;
      });
    }
  }

  void _resetImportCost() {
    setState(() {
      for (final c in [_usdPerKg, _packingUsd, _clearingPerKg, _usdNaira, _productWeight]) {
        c.clear();
      }
      _productUsd = null;
      _packingNaira = null;
      _clearingNaira = null;
      _importTotalNaira = null;
      _importError = null;
    });
  }

  void _resetParcel() {
    setState(() {
      _parcelKg.clear(); _parcelUnits.clear(); _freightRate=null; _cartonShare=null;
      _chargeableKg=null; _parcelCost=null; _unitFreight=null; _freightError=null;
    });
  }
  String _money(double v) => '₦${v.toStringAsFixed(2).replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'),(m)=>'${m[1]},')}';

  Widget _heading(String title,String subtitle,IconData icon) {
    final s=Theme.of(context).colorScheme;
    return Padding(padding: const EdgeInsets.only(top:22,bottom:12), child: Row(children:[
      Container(width:40,height:40,decoration:BoxDecoration(color:s.primaryContainer,borderRadius:BorderRadius.circular(13)),child:Icon(icon,color:s.onPrimaryContainer)),
      const SizedBox(width:12), Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(title,style:const TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
        const SizedBox(height:3),Text(subtitle,style:TextStyle(fontSize:11,color:s.onSurfaceVariant)),
      ])),
    ]));
  }
  Widget _field(TextEditingController c,String label,{String? prefix,String? suffix,TextInputType? keyboard}) => TextField(
    controller:c,keyboardType:keyboard??const TextInputType.numberWithOptions(decimal:true),
    onChanged:(_){setState((){
      if(c==_naira||c==_yuanPaid){_rate=null;_clearOrderResult();}
      if(c==_orderYuan||c==_units)_clearOrderResult();
      if(c==_bill||c==_shipmentKg||c==_cartonKg||c==_parcelCount||c==_parcelKg||c==_parcelUnits){
        _freightRate=null;_cartonShare=null;_chargeableKg=null;_parcelCost=null;_unitFreight=null;
      }
    });},
    decoration:InputDecoration(labelText:label,prefixText:prefix,suffixText:suffix,border:const OutlineInputBorder(),isDense:true),
  );
  Widget _error(String? e) {
    if(e==null)return const SizedBox.shrink();
    final s=Theme.of(context).colorScheme;
    return Container(margin:const EdgeInsets.only(top:10),padding:const EdgeInsets.all(12),
      decoration:BoxDecoration(color:s.errorContainer,borderRadius:BorderRadius.circular(12)),
      child:Text(e,style:TextStyle(color:s.onErrorContainer,fontWeight:FontWeight.w700)));
  }
  Widget _results(String title,List<Widget> rows) {
    final s=Theme.of(context).colorScheme;
    return Card(color:s.primaryContainer.withValues(alpha:.35),child:Padding(padding:const EdgeInsets.all(15),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(title,style:const TextStyle(fontSize:15,fontWeight:FontWeight.w900)),
        const SizedBox(height:8),...rows,
      ])));
  }
  Widget _row(String label,String value,{bool strong=false})=>Padding(padding:const EdgeInsets.symmetric(vertical:4),
    child:Row(children:[Expanded(child:Text(label,style:TextStyle(fontWeight:strong?FontWeight.w900:FontWeight.w600))),
      Text(value,style:TextStyle(fontWeight:FontWeight.w900,fontSize:strong?15:13))]));

  @override
  Widget build(BuildContext context) {
    final s=Theme.of(context).colorScheme;
    return Scaffold(appBar:AppBar(title:const Text('Offline cost calculator')),
      body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,30),children:[
        Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(
          gradient:LinearGradient(colors:[s.primary,s.primary.withValues(alpha:.82)]),borderRadius:BorderRadius.circular(18)),
          child:const Row(children:[Icon(Icons.offline_bolt_rounded,color:Colors.white,size:30),SizedBox(width:12),
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text('Works without sign-in or internet',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
              SizedBox(height:4),Text('Two independent calculators. All calculations stay on this device.',style:TextStyle(color:Colors.white,fontSize:11)),
            ]))])),
        _heading('1. Product pricing','Use one joint transaction payment to price each product order.',Icons.currency_exchange_rounded),
        _field(_naira,'Total naira debited',prefix:'₦'),const SizedBox(height:10),
        _field(_yuanPaid,'Total yuan paid in the transaction',prefix:'¥'),const SizedBox(height:10),
        FilledButton.icon(onPressed:_calculateRate,icon:const Icon(Icons.calculate_outlined),label:const Text('Calculate transaction rate')),
        if(_rate!=null)_results('Transaction rate',[_row('Exchange rate','₦${_rate!.toStringAsFixed(4)} per ¥1',strong:true)]),
        const SizedBox(height:12),
        _field(_orderYuan,'Price of this order in yuan',prefix:'¥'),const SizedBox(height:10),
        _field(_units,'Number of units in this order',keyboard:TextInputType.number),const SizedBox(height:10),
        FilledButton.icon(onPressed:_calculateOrder,icon:const Icon(Icons.price_check_rounded),label:const Text('Calculate this order')),
        _error(_priceError),
        if(_orderNaira!=null)_results('Order price result',[
          _row('Total order price in naira',_money(_orderNaira!),strong:true),
          _row('Price per unit in yuan','¥${_unitYuan!.toStringAsFixed(4)}'),
          _row('Price per unit in naira',_money(_unitNaira!),strong:true),
        ]),
        OutlinedButton.icon(onPressed:_clearOrder,icon:const Icon(Icons.backspace_outlined),label:const Text('Clear order and calculate another')),
        const Divider(height:36),
        _heading('2. Product import cost',
          'Calculate product price, one fixed packing fee and per-kg clearing in naira.',
          Icons.inventory_2_outlined),
        _field(_usdPerKg, 'Rate per kg in dollars', prefix: r','Enter shipment details once, then calculate one parcel at a time.',Icons.local_shipping_outlined),
        _field(_bill,'Total amount billed for the shipment',prefix:'₦'),const SizedBox(height:10),
        _field(_shipmentKg,'Total weight of the shipment',suffix:'kg'),const SizedBox(height:10),
        _field(_cartonKg,'Weight of the outer packaging carton',suffix:'kg'),const SizedBox(height:10),
        _field(_parcelCount,'Number of parcels inside that carton',keyboard:TextInputType.number),
        Builder(builder:(context){
          final box=double.tryParse(_cartonKg.text.replaceAll(',',''));
          final count=int.tryParse(_parcelCount.text.replaceAll(',',''));
          if(box==null||!box.isFinite||count==null||count<=0)return const SizedBox.shrink();
          return Padding(padding:const EdgeInsets.only(top:8),child:Text(
            'Theoretical carton allowance: ${(box/count).toStringAsFixed(3)} kg per parcel',
            style:TextStyle(color:s.primary,fontWeight:FontWeight.w800)));
        }),
        const Divider(height:28),
        const Text('Current parcel',style:TextStyle(fontSize:14,fontWeight:FontWeight.w900)),
        const SizedBox(height:10),
        _field(_parcelKg,'Actual weight of this parcel',suffix:'kg'),const SizedBox(height:10),
        _field(_parcelUnits,'Number of units in this parcel (optional)',keyboard:TextInputType.number),
        const SizedBox(height:10),
        FilledButton.icon(onPressed:_calculateParcel,icon:const Icon(Icons.calculate_outlined),label:const Text('Calculate parcel shipping cost')),
        _error(_freightError),
        if(_parcelCost!=null)_results('Parcel shipping result',[
          _row('Shipping rate per kg','${_money(_freightRate!)} / kg'),
          _row('Shared carton weight','${_cartonShare!.toStringAsFixed(3)} kg'),
          _row('Chargeable parcel weight','${_chargeableKg!.toStringAsFixed(3)} kg',strong:true),
          _row('Shipping cost for this parcel',_money(_parcelCost!),strong:true),
          if(_unitFreight!=null)_row('Shipping cost per unit',_money(_unitFreight!),strong:true),
        ]),
        OutlinedButton.icon(onPressed:_resetParcel,icon:const Icon(Icons.refresh_rounded),label:const Text('Reset parcel (keep shipment details)')),
        Text('Reset clears only parcel weight, unit count and results. The shipment bill, total shipment weight, carton weight and parcel count remain.',
          style:TextStyle(fontSize:11,color:s.onSurfaceVariant,height:1.4)),
      ]));
  }
}
),
        const SizedBox(height:10),
        _field(_packingUsd, 'Fixed packing fee for the whole product', prefix: r','Enter shipment details once, then calculate one parcel at a time.',Icons.local_shipping_outlined),
        _field(_bill,'Total amount billed for the shipment',prefix:'₦'),const SizedBox(height:10),
        _field(_shipmentKg,'Total weight of the shipment',suffix:'kg'),const SizedBox(height:10),
        _field(_cartonKg,'Weight of the outer packaging carton',suffix:'kg'),const SizedBox(height:10),
        _field(_parcelCount,'Number of parcels inside that carton',keyboard:TextInputType.number),
        Builder(builder:(context){
          final box=double.tryParse(_cartonKg.text.replaceAll(',',''));
          final count=int.tryParse(_parcelCount.text.replaceAll(',',''));
          if(box==null||!box.isFinite||count==null||count<=0)return const SizedBox.shrink();
          return Padding(padding:const EdgeInsets.only(top:8),child:Text(
            'Theoretical carton allowance: ${(box/count).toStringAsFixed(3)} kg per parcel',
            style:TextStyle(color:s.primary,fontWeight:FontWeight.w800)));
        }),
        const Divider(height:28),
        const Text('Current parcel',style:TextStyle(fontSize:14,fontWeight:FontWeight.w900)),
        const SizedBox(height:10),
        _field(_parcelKg,'Actual weight of this parcel',suffix:'kg'),const SizedBox(height:10),
        _field(_parcelUnits,'Number of units in this parcel (optional)',keyboard:TextInputType.number),
        const SizedBox(height:10),
        FilledButton.icon(onPressed:_calculateParcel,icon:const Icon(Icons.calculate_outlined),label:const Text('Calculate parcel shipping cost')),
        _error(_freightError),
        if(_parcelCost!=null)_results('Parcel shipping result',[
          _row('Shipping rate per kg','${_money(_freightRate!)} / kg'),
          _row('Shared carton weight','${_cartonShare!.toStringAsFixed(3)} kg'),
          _row('Chargeable parcel weight','${_chargeableKg!.toStringAsFixed(3)} kg',strong:true),
          _row('Shipping cost for this parcel',_money(_parcelCost!),strong:true),
          if(_unitFreight!=null)_row('Shipping cost per unit',_money(_unitFreight!),strong:true),
        ]),
        OutlinedButton.icon(onPressed:_resetParcel,icon:const Icon(Icons.refresh_rounded),label:const Text('Reset parcel (keep shipment details)')),
        Text('Reset clears only parcel weight, unit count and results. The shipment bill, total shipment weight, carton weight and parcel count remain.',
          style:TextStyle(fontSize:11,color:s.onSurfaceVariant,height:1.4)),
      ]));
  }
}
),
        const SizedBox(height:10),
        _field(_clearingPerKg, 'Clearing fee per kg in naira', prefix: '₦'),
        const SizedBox(height:10),
        _field(_usdNaira, 'Dollar-to-naira exchange rate', prefix: '₦ / ,'Enter shipment details once, then calculate one parcel at a time.',Icons.local_shipping_outlined),
        _field(_bill,'Total amount billed for the shipment',prefix:'₦'),const SizedBox(height:10),
        _field(_shipmentKg,'Total weight of the shipment',suffix:'kg'),const SizedBox(height:10),
        _field(_cartonKg,'Weight of the outer packaging carton',suffix:'kg'),const SizedBox(height:10),
        _field(_parcelCount,'Number of parcels inside that carton',keyboard:TextInputType.number),
        Builder(builder:(context){
          final box=double.tryParse(_cartonKg.text.replaceAll(',',''));
          final count=int.tryParse(_parcelCount.text.replaceAll(',',''));
          if(box==null||!box.isFinite||count==null||count<=0)return const SizedBox.shrink();
          return Padding(padding:const EdgeInsets.only(top:8),child:Text(
            'Theoretical carton allowance: ${(box/count).toStringAsFixed(3)} kg per parcel',
            style:TextStyle(color:s.primary,fontWeight:FontWeight.w800)));
        }),
        const Divider(height:28),
        const Text('Current parcel',style:TextStyle(fontSize:14,fontWeight:FontWeight.w900)),
        const SizedBox(height:10),
        _field(_parcelKg,'Actual weight of this parcel',suffix:'kg'),const SizedBox(height:10),
        _field(_parcelUnits,'Number of units in this parcel (optional)',keyboard:TextInputType.number),
        const SizedBox(height:10),
        FilledButton.icon(onPressed:_calculateParcel,icon:const Icon(Icons.calculate_outlined),label:const Text('Calculate parcel shipping cost')),
        _error(_freightError),
        if(_parcelCost!=null)_results('Parcel shipping result',[
          _row('Shipping rate per kg','${_money(_freightRate!)} / kg'),
          _row('Shared carton weight','${_cartonShare!.toStringAsFixed(3)} kg'),
          _row('Chargeable parcel weight','${_chargeableKg!.toStringAsFixed(3)} kg',strong:true),
          _row('Shipping cost for this parcel',_money(_parcelCost!),strong:true),
          if(_unitFreight!=null)_row('Shipping cost per unit',_money(_unitFreight!),strong:true),
        ]),
        OutlinedButton.icon(onPressed:_resetParcel,icon:const Icon(Icons.refresh_rounded),label:const Text('Reset parcel (keep shipment details)')),
        Text('Reset clears only parcel weight, unit count and results. The shipment bill, total shipment weight, carton weight and parcel count remain.',
          style:TextStyle(fontSize:11,color:s.onSurfaceVariant,height:1.4)),
      ]));
  }
}
),
        const SizedBox(height:10),
        _field(_productWeight, 'Product weight', suffix: 'kg'),
        const SizedBox(height:10),
        FilledButton.icon(
          onPressed: _calculateImportCost,
          icon: const Icon(Icons.calculate_outlined),
          label: const Text('Calculate product import cost'),
        ),
        _error(_importError),
        if (_importTotalNaira != null)
          _results('Product import cost result', [
            _row('Product cost in dollars',
              r','Enter shipment details once, then calculate one parcel at a time.',Icons.local_shipping_outlined),
        _field(_bill,'Total amount billed for the shipment',prefix:'₦'),const SizedBox(height:10),
        _field(_shipmentKg,'Total weight of the shipment',suffix:'kg'),const SizedBox(height:10),
        _field(_cartonKg,'Weight of the outer packaging carton',suffix:'kg'),const SizedBox(height:10),
        _field(_parcelCount,'Number of parcels inside that carton',keyboard:TextInputType.number),
        Builder(builder:(context){
          final box=double.tryParse(_cartonKg.text.replaceAll(',',''));
          final count=int.tryParse(_parcelCount.text.replaceAll(',',''));
          if(box==null||!box.isFinite||count==null||count<=0)return const SizedBox.shrink();
          return Padding(padding:const EdgeInsets.only(top:8),child:Text(
            'Theoretical carton allowance: ${(box/count).toStringAsFixed(3)} kg per parcel',
            style:TextStyle(color:s.primary,fontWeight:FontWeight.w800)));
        }),
        const Divider(height:28),
        const Text('Current parcel',style:TextStyle(fontSize:14,fontWeight:FontWeight.w900)),
        const SizedBox(height:10),
        _field(_parcelKg,'Actual weight of this parcel',suffix:'kg'),const SizedBox(height:10),
        _field(_parcelUnits,'Number of units in this parcel (optional)',keyboard:TextInputType.number),
        const SizedBox(height:10),
        FilledButton.icon(onPressed:_calculateParcel,icon:const Icon(Icons.calculate_outlined),label:const Text('Calculate parcel shipping cost')),
        _error(_freightError),
        if(_parcelCost!=null)_results('Parcel shipping result',[
          _row('Shipping rate per kg','${_money(_freightRate!)} / kg'),
          _row('Shared carton weight','${_cartonShare!.toStringAsFixed(3)} kg'),
          _row('Chargeable parcel weight','${_chargeableKg!.toStringAsFixed(3)} kg',strong:true),
          _row('Shipping cost for this parcel',_money(_parcelCost!),strong:true),
          if(_unitFreight!=null)_row('Shipping cost per unit',_money(_unitFreight!),strong:true),
        ]),
        OutlinedButton.icon(onPressed:_resetParcel,icon:const Icon(Icons.refresh_rounded),label:const Text('Reset parcel (keep shipment details)')),
        Text('Reset clears only parcel weight, unit count and results. The shipment bill, total shipment weight, carton weight and parcel count remain.',
          style:TextStyle(fontSize:11,color:s.onSurfaceVariant,height:1.4)),
      ]));
  }
}
 + _productUsd!.toStringAsFixed(2)),
            _row('Fixed packing fee converted to naira', _money(_packingNaira!)),
            _row('Clearing cost in naira', _money(_clearingNaira!)),
            _row('Final total cost in naira', _money(_importTotalNaira!), strong: true),
          ]),
        OutlinedButton.icon(
          onPressed: _resetImportCost,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Clear product import calculation'),
        ),
        const Divider(height:36),
        _heading('3. Shipment cost','Enter shipment details once, then calculate one parcel at a time.',Icons.local_shipping_outlined),
        _field(_bill,'Total amount billed for the shipment',prefix:'₦'),const SizedBox(height:10),
        _field(_shipmentKg,'Total weight of the shipment',suffix:'kg'),const SizedBox(height:10),
        _field(_cartonKg,'Weight of the outer packaging carton',suffix:'kg'),const SizedBox(height:10),
        _field(_parcelCount,'Number of parcels inside that carton',keyboard:TextInputType.number),
        Builder(builder:(context){
          final box=double.tryParse(_cartonKg.text.replaceAll(',',''));
          final count=int.tryParse(_parcelCount.text.replaceAll(',',''));
          if(box==null||!box.isFinite||count==null||count<=0)return const SizedBox.shrink();
          return Padding(padding:const EdgeInsets.only(top:8),child:Text(
            'Theoretical carton allowance: ${(box/count).toStringAsFixed(3)} kg per parcel',
            style:TextStyle(color:s.primary,fontWeight:FontWeight.w800)));
        }),
        const Divider(height:28),
        const Text('Current parcel',style:TextStyle(fontSize:14,fontWeight:FontWeight.w900)),
        const SizedBox(height:10),
        _field(_parcelKg,'Actual weight of this parcel',suffix:'kg'),const SizedBox(height:10),
        _field(_parcelUnits,'Number of units in this parcel (optional)',keyboard:TextInputType.number),
        const SizedBox(height:10),
        FilledButton.icon(onPressed:_calculateParcel,icon:const Icon(Icons.calculate_outlined),label:const Text('Calculate parcel shipping cost')),
        _error(_freightError),
        if(_parcelCost!=null)_results('Parcel shipping result',[
          _row('Shipping rate per kg','${_money(_freightRate!)} / kg'),
          _row('Shared carton weight','${_cartonShare!.toStringAsFixed(3)} kg'),
          _row('Chargeable parcel weight','${_chargeableKg!.toStringAsFixed(3)} kg',strong:true),
          _row('Shipping cost for this parcel',_money(_parcelCost!),strong:true),
          if(_unitFreight!=null)_row('Shipping cost per unit',_money(_unitFreight!),strong:true),
        ]),
        OutlinedButton.icon(onPressed:_resetParcel,icon:const Icon(Icons.refresh_rounded),label:const Text('Reset parcel (keep shipment details)')),
        Text('Reset clears only parcel weight, unit count and results. The shipment bill, total shipment weight, carton weight and parcel count remain.',
          style:TextStyle(fontSize:11,color:s.onSurfaceVariant,height:1.4)),
      ]));
  }
}
