import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:location/location.dart';
import 'package:solar_calculator/solar_calculator.dart';

import '../data/local_database.dart';

enum OmaThemePreference {
  system,
  sunsetToSunrise,
  light,
  dark,
}

class OmaThemeController {
  OmaThemeController._();

  static const _metaKey = 'theme_preference';

  static final preference = ValueNotifier<OmaThemePreference>(
    OmaThemePreference.system,
  );

  static final resolvedMode = ValueNotifier<ThemeMode>(
    ThemeMode.light,
  );

  static LocalDatabase? _local;
  static bool _initialized = false;
  static Future<void>? _initializing;

  // GPS is only needed to determine the solar location. Reuse the last
  // successful coordinates instead of waking the location provider on every
  // minute tick, app resume, or theme refresh.
  static double? _cachedLatitude;
  static double? _cachedLongitude;
  static Future<void>? _locationLookup;

  static Future<void> initialize(LocalDatabase local) async {
    if (_initialized) return;
    final pending = _initializing;
    if (pending != null) return pending;

    // Share one initialization across concurrent callers, but mark the
    // controller ready only after storage and theme resolution both succeed.
    // A transient database read failure must remain retryable on app startup.
    final initializing = () async {
      _local = local;
      final saved = await local.getMeta(_metaKey);
      preference.value = _decode(saved);
      await refresh();
      _initialized = true;
    }();
    _initializing = initializing;
    try {
      await initializing;
    } finally {
      if (identical(_initializing, initializing)) {
        _initializing = null;
      }
    }
  }

  static OmaThemePreference _decode(String? value) {
    switch (value) {
      case 'sunset_to_sunrise':
        return OmaThemePreference.sunsetToSunrise;
      case 'light':
        return OmaThemePreference.light;
      case 'dark':
        return OmaThemePreference.dark;
      default:
        return OmaThemePreference.system;
    }
  }

  static String _encode(OmaThemePreference value) {
    switch (value) {
      case OmaThemePreference.system:
        return 'system';
      case OmaThemePreference.sunsetToSunrise:
        return 'sunset_to_sunrise';
      case OmaThemePreference.light:
        return 'light';
      case OmaThemePreference.dark:
        return 'dark';
    }
  }

  static Future<void> setPreference(OmaThemePreference value) async {
    // Request location only after the user explicitly selects the
    // sunset-to-sunrise theme. Permission prompts must not block app startup.
    if (value == OmaThemePreference.sunsetToSunrise && !kIsWeb) {
      try {
        final location = Location();
        if (await location.serviceEnabled()) {
          final permission = await location.hasPermission();
          if (permission == PermissionStatus.denied) {
            await location.requestPermission();
          }
        }
      } catch (_) {
        // The theme still works with its deterministic time-based fallback.
      }
    }

    preference.value = value;
    await _local?.setMeta(_metaKey, _encode(value));
    await refresh();
  }

  static Future<void> refresh({Brightness? systemBrightness}) async {
    final choice = preference.value;

    switch (choice) {
      case OmaThemePreference.light:
        resolvedMode.value = ThemeMode.light;
        return;
      case OmaThemePreference.dark:
        resolvedMode.value = ThemeMode.dark;
        return;
      case OmaThemePreference.system:
        final brightness =
            systemBrightness ??
            WidgetsBinding.instance.platformDispatcher.platformBrightness;
        resolvedMode.value = brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light;
        return;
      case OmaThemePreference.sunsetToSunrise:
        final dark = await _isDarkBySun();
        resolvedMode.value = dark ? ThemeMode.dark : ThemeMode.light;
    }
  }

  static Future<bool> _isDarkBySun() async {
    try {
      // Resolve coordinates once, then calculate sunrise/sunset locally.
      // Repeated theme refreshes must not repeatedly wake GPS hardware.
      if (_cachedLatitude == null || _cachedLongitude == null) {
        final pending = _locationLookup;
        if (pending != null) {
          await pending;
        } else {
          final lookup = () async {
            final location = Location();
            final serviceEnabled = await location.serviceEnabled();
            if (!serviceEnabled) return;
            final permission = await location.hasPermission();
            if (permission != PermissionStatus.granted) return;
            final position = await location.getLocation();
            final latitude = position.latitude;
            final longitude = position.longitude;
            if (latitude != null && longitude != null) {
              _cachedLatitude = latitude;
              _cachedLongitude = longitude;
            }
          }();
          _locationLookup = lookup;
          try {
            await lookup;
          } finally {
            if (identical(_locationLookup, lookup)) _locationLookup = null;
          }
        }
      }

      final latitude = _cachedLatitude;
      final longitude = _cachedLongitude;
      if (latitude == null || longitude == null) return _fallbackDarkness();

      final now = DateTime.now();
      final offset = now.timeZoneOffset.inMinutes / 60.0;

      final instant = Instant(
        year: now.year,
        month: now.month,
        day: now.day,
        hour: now.hour,
        minute: now.minute,
        second: now.second,
        timeZoneOffset: offset,
      );

      final solar = SolarCalculator(
        instant,
        latitude,
        longitude,
        offset,
      );

      return solar.isHoursOfDarkness;
    } catch (_) {
      return _fallbackDarkness();
    }
  }

  static bool _fallbackDarkness() {
    final now = DateTime.now();
    final hour = now.hour + now.minute / 60.0;
    return hour < 6 || hour >= 18;
  }

  static String label(OmaThemePreference value) {
    switch (value) {
      case OmaThemePreference.system:
        return 'System';
      case OmaThemePreference.sunsetToSunrise:
        return 'Sunset to sunrise';
      case OmaThemePreference.light:
        return 'Light';
      case OmaThemePreference.dark:
        return 'Dark';
    }
  }

  static IconData icon(OmaThemePreference value) {
    switch (value) {
      case OmaThemePreference.system:
        return Icons.settings_suggest_outlined;
      case OmaThemePreference.sunsetToSunrise:
        return Icons.brightness_6_outlined;
      case OmaThemePreference.light:
        return Icons.light_mode_outlined;
      case OmaThemePreference.dark:
        return Icons.dark_mode_outlined;
    }
  }
}
