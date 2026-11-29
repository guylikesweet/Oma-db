import 'package:flutter/material.dart';

import 'core/theme_controller.dart';

class ThemeSettingsPage extends StatelessWidget {
  const ThemeSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<OmaThemePreference>(
      valueListenable: OmaThemeController.preference,
      builder: (context, selected, _) {
        return Scaffold(
          appBar: AppBar(title: const Text('Appearance')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [scheme.primary, scheme.primary.withValues(alpha: .82)],
                  ),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .16),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(Icons.palette_rounded, color: Colors.white, size: 27),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Make Oma feel like yours', style: TextStyle(
                        color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900,
                      )),
                      SizedBox(height: 5),
                      Text('Choose the appearance that feels right on this device.',
                        style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.4)),
                    ],
                  )),
                ]),
              ),
              const SizedBox(height: 20),
              Text('THEME PREFERENCE', style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.primary, letterSpacing: 1.2, fontWeight: FontWeight.w900,
              )),
              const SizedBox(height: 9),
              Card(
                child: RadioGroup<OmaThemePreference>(
                  groupValue: selected,
                  onChanged: (next) {
                    if (next != null) OmaThemeController.setPreference(next);
                  },
                  child: Column(
                    children: OmaThemePreference.values.map((value) {
                      final active = selected == value;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          decoration: BoxDecoration(
                            color: active ? scheme.primary.withValues(alpha: .07) : Colors.transparent,
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: RadioListTile<OmaThemePreference>(
                            value: value,
                            secondary: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: active ? scheme.primaryContainer : scheme.surfaceContainer,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(OmaThemeController.icon(value),
                                color: active ? scheme.primary : scheme.onSurfaceVariant),
                            ),
                            title: Text(OmaThemeController.label(value),
                              style: TextStyle(fontWeight: active ? FontWeight.w900 : FontWeight.w700)),
                            subtitle: Text(_description(value)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.lightbulb_outline_rounded, color: scheme.secondary),
                    const SizedBox(width: 11),
                    Expanded(child: Text(
                      'Your choice is saved on this device. It changes the app appearance without changing your business data or account settings.',
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12, height: 1.45),
                    )),
                  ]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _description(OmaThemePreference value) {
    switch (value) {
      case OmaThemePreference.system:
        return 'Automatically follow your phone or browser setting.';
      case OmaThemePreference.sunsetToSunrise:
        return 'Switch with local daylight when device location is available.';
      case OmaThemePreference.light:
        return 'Keep OmaSales bright throughout the day.';
      case OmaThemePreference.dark:
        return 'Use a darker interface for low-light environments.';
    }
  }
}
