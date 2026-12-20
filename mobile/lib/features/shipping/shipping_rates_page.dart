import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';

class RatesPage extends StatelessWidget {
  const RatesPage({super.key, required this.api, this.isAdmin = false});

  final ApiClient api;
  final bool isAdmin;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Shipping rates'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Courier'),
              Tab(text: 'Monthly'),
            ],
          ),
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              padding: const EdgeInsets.fromLTRB(19, 18, 18, 18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF062F24), Color(0xFF087653), Color(0xFF104D3B)],
                ),
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF07583F).withValues(alpha: .17),
                    blurRadius: 22,
                    offset: const Offset(0, 9),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('LOGISTICS INTELLIGENCE',
                          style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9,
                            fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                        const SizedBox(height: 7),
                        const Text('Shipping rates',
                          style: TextStyle(color: Colors.white, fontSize: 23,
                            fontWeight: FontWeight.w900, letterSpacing: -.6)),
                        const SizedBox(height: 5),
                        Text(
                          isAdmin
                              ? 'Control the pricing behind every delivery.'
                              : 'View current business shipping prices.',
                          style: const TextStyle(color: Colors.white70, fontSize: 11, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(color: Colors.white.withValues(alpha: .16)),
                    ),
                    child: const Icon(Icons.route_rounded, color: Color(0xFFFFA17B), size: 28),
                  ),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _RateList(
                    api: api,
                    courier: true,
                    isAdmin: isAdmin,
                  ),
                  _MonthlyRates(api: api, isAdmin: isAdmin),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Monthly rates: Sea (NGN per CBM) and Air (NGN per volumetric kg) are
/// both set here, one list each.
class _MonthlyRates extends StatefulWidget {
  const _MonthlyRates({required this.api, this.isAdmin = false});

  final ApiClient api;
  final bool isAdmin;

  @override
  State<_MonthlyRates> createState() => _MonthlyRatesState();
}

class _MonthlyRatesState extends State<_MonthlyRates> {
  String selectedRate = 'sea';

  @override
  Widget build(BuildContext context) {
    final air = selectedRate != 'sea';
    final rateType = air ? selectedRate : 'normal';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'sea', label: Text('Sea'), icon: Icon(Icons.directions_boat)),
              ButtonSegment(value: 'normal', label: Text('Normal Air'), icon: Icon(Icons.flight)),
              ButtonSegment(value: 'express', label: Text('Express Air'), icon: Icon(Icons.bolt)),
            ],
            selected: {selectedRate},
            onSelectionChanged: (value) => setState(() => selectedRate = value.first),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            selectedRate == 'sea'
                ? 'Sea freight · ₦ per CBM'
                : (selectedRate == 'express' ? 'Express Air' : 'Normal Air') + ' · ₦ per volumetric kg',
            style: const TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ),
        Expanded(
          child: _RateList(
            key: ValueKey(selectedRate),
            api: widget.api,
            courier: false,
            air: air,
            airType: rateType,
            isAdmin: widget.isAdmin,
          ),
        ),
      ],
    );
  }
}

class _RateList extends StatefulWidget {
  const _RateList({
    super.key,
    required this.api,
    required this.courier,
    this.air = false,
    this.airType = 'normal',
    this.isAdmin = false,
  });

  final ApiClient api;
  final bool courier;

  /// Monthly AIR rates (₦ per volumetric kg). false = courier or monthly SEA (₦ per CBM).
  final bool air;
  final String airType;
  final bool isAdmin;

  @override
  State<_RateList> createState() =>
      _RateListState();
}

class _RateListState extends State<_RateList> {
  List<dynamic> rows = [];
  bool busy = true;
  String? loadError;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        busy = true;
        loadError = null;
      });
    }
    try {
      rows = widget.courier
          ? await widget.api.courierRates()
          : widget.air
              ? (await widget.api.airRates()).where((row) => (row is Map ? (row['rate_type'] ?? 'normal') : 'normal') == widget.airType).toList()
              : await widget.api.monthlyRates();
    } catch (error) {
      loadError = userFacingError(error);
    }

    if (mounted) {
      setState(() => busy = false);
    }
  }

  Future<void> add() async {
    final first = TextEditingController();
    final rate = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(
            widget.courier
                ? 'Courier rate'
                : widget.air
                    ? 'Monthly Air rate'
                    : 'Monthly Sea rate',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.courier)
                TextField(controller: first, decoration: const InputDecoration(labelText: 'State')),
              if (!widget.courier)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Effective month: ' + DateTime.now().year.toString() + '-' +
                        DateTime.now().month.toString().padLeft(2, '0') +
                        ' (assigned automatically)',
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 14),
              TextField(
                controller: rate,
                keyboardType:
                    const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration:
                    InputDecoration(
                  labelText: widget.air
                      ? 'Rate per volumetric kg'
                      : 'Rate per CBM',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    if (ok != true) return;

    final parsedRate =
        double.tryParse(rate.text.trim());

    if (parsedRate == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enter a valid rate.',
            ),
          ),
        );
      }
      return;
    }

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing shipping rates.',
    )) return;

    try {
      if (widget.courier) {
        await widget.api.createCourierRate({
          'state': first.text.trim(),
          'rate_per_cbm': parsedRate,
        });
      } else if (widget.air) {
        await widget.api.createAirRate({
          'rate_type': widget.airType,
          'rate_per_kg': parsedRate,
        });
      } else {
        await widget.api.createMonthlyRate({
          'rate_per_cbm': parsedRate,
        });
      }

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> editRate(
    Map<String, dynamic> row,
  ) async {
    final first = TextEditingController(
      text: widget.courier
          ? '${row['state'] ?? ''}'
          : '${row['month'] ?? ''}',
    );

    final rate = TextEditingController(
      text: widget.air
          ? '${row['rate_per_kg'] ?? ''}'
          : '${row['rate_per_cbm'] ?? ''}',
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Edit rate'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.courier)
                TextField(controller: first, decoration: const InputDecoration(labelText: 'State')),
              if (!widget.courier)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Effective month: ' + (row['month']?.toString() ?? '') + ' · system-managed',
                    style: Theme.of(dialogContext).textTheme.bodySmall),
                ),
              const SizedBox(height: 14),
              TextField(
                controller: rate,
                keyboardType:
                    const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration:
                    InputDecoration(
                  labelText: widget.air
                      ? 'Rate per volumetric kg'
                      : 'Rate per CBM',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    if (ok != true) return;

    final parsedRate =
        double.tryParse(rate.text.trim());

    if (parsedRate == null) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing shipping rates.',
    )) return;

    try {
      final id = row['id'] as int;

      if (widget.courier) {
        await widget.api.updateCourierRate(
          id,
          {
            'state': first.text.trim(),
            'rate_per_cbm': parsedRate,
          },
        );
      } else if (widget.air) {
        await widget.api.updateAirRate(
          id,
          {
            'rate_type': widget.airType,
            'rate_per_kg': parsedRate,
          },
        );
      } else {
        await widget.api.updateMonthlyRate(
          id,
          {
            'rate_per_cbm': parsedRate,
          },
        );
      }

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> deleteRate(
    Map<String, dynamic> row,
  ) async {
    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before deleting this shipping rate.',
    )) return;

    try {
      final id = row['id'] as int;

      if (widget.courier) {
        await widget.api.deleteCourierRate(id);
      } else if (widget.air) {
        await widget.api.deleteAirRate(id);
      } else {
        await widget.api.deleteMonthlyRate(id);
      }

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          children: [
            ListTile(
              title: Text(
                widget.courier
                    ? 'Courier rates'
                    : widget.air
                        ? 'Monthly Air rates'
                        : 'Monthly Sea rates',
              ),
              subtitle: widget.isAdmin
                  ? null
                  : const Text('Editing this rate is admin-only'),
              trailing: widget.isAdmin
                  ? IconButton(
                      onPressed: add,
                      icon: const Icon(Icons.add),
                    )
                  : const Icon(Icons.lock_outline),
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: BrandLoader()),
              )
            else if (loadError != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Icon(
                      Icons.cloud_off_rounded,
                      color: Theme.of(context).colorScheme.error,
                      size: 30,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      loadError!,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: load,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              )
            else if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 30, horizontal: 16),
                child: Center(child: Text('No rates have been added yet.')),
              )
            else
            ...rows.map(
              (raw) {
                final row =
                    Map<String, dynamic>.from(
                  raw as Map,
                );

                return ListTile(
                  title: Text(
                    widget.courier
                        ? '${row['state'] ?? ''}'
                        : '${row['month'] ?? ''}',
                  ),
                  subtitle: Text(
                    '${(widget.air ? row['rate_per_kg'] : row['rate_per_cbm']) ?? 0}',
                  ),
                  onTap: widget.isAdmin ? () => editRate(row) : null,
                  trailing: widget.isAdmin
                      ? IconButton(
                          icon: const Icon(
                            Icons.delete_outline,
                          ),
                          onPressed: () => deleteRate(row),
                        )
                      : null,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

