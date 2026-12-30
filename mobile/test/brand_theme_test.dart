import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oma_mobile/core/brand_theme.dart';

void main() {
  group('OmaSales design system', () {
    test('keeps the Oma green and orange brand roles consistent', () {
      final theme = brandTheme(Brightness.light);
      expect(theme.colorScheme.primary, const Color(0xFF087B56));
      expect(theme.colorScheme.secondary, brandOrange);
      expect(theme.useMaterial3, isTrue);
    });

    test('provides readable text hierarchy and consistent form controls', () {
      final theme = brandTheme(Brightness.light);
      expect(theme.textTheme.headlineLarge!.fontSize, greaterThanOrEqualTo(28));
      expect(theme.textTheme.bodyMedium!.fontSize, greaterThanOrEqualTo(13));
      expect(theme.inputDecorationTheme.filled, isTrue);
      expect(theme.inputDecorationTheme.contentPadding!.vertical, greaterThanOrEqualTo(14));
    });

    test('keeps touch targets practical and surfaces themed in dark mode', () {
      final light = brandTheme(Brightness.light);
      final dark = brandTheme(Brightness.dark);
      expect(light.filledButtonTheme.style!.minimumSize!.resolve({})!.height, greaterThanOrEqualTo(48));
      expect(light.iconButtonTheme.style!.minimumSize!.resolve({})!.width, greaterThanOrEqualTo(48));
      expect(light.textButtonTheme.style!.minimumSize!.resolve({})!.height, greaterThanOrEqualTo(48));
      expect(dark.colorScheme.surface, isNot(light.colorScheme.surface));
      expect(dark.colorScheme.onSurface, isNot(light.colorScheme.onSurface));
    });
  });
}
