import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart'
    show TomStateStyle, TomThemeResources, TomThemeScope;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/theme.dart';
import 'support/scope.dart';

/// The theme resource (tsm_i18n3): the shipped file builds the theme the
/// app had in code, an override changes it, a missing entry falls back.
void main() {
  final shipped = TomThemeResources.fromJson(shippedThemeSource());

  tearDown(() => tomSecretsInstallTheme(shipped));

  ThemeData themeWith(TomThemeResources theme, Brightness brightness) {
    tomSecretsInstallTheme(theme);
    return tomSecretsTheme(brightness);
  }

  group('the shipped resource', () {
    for (final brightness in Brightness.values) {
      test('builds the same ${brightness.name} theme as the fallbacks', () {
        final fromResource = themeWith(shipped, brightness);
        final fallback = themeWith(TomThemeResources.empty, brightness);
        expect(fromResource, fallback);
        expect(
          fromResource.colorScheme,
          ColorScheme.fromSeed(
            seedColor: const Color(0xFF2E6B5A),
            brightness: brightness,
          ),
        );
        expect(fromResource.textTheme.bodyMedium?.fontSize, 13);
        expect(fromResource.visualDensity, VisualDensity.compact);
      });
    }

    test('holds the spacing scale, palettes and status colours', () {
      tomSecretsInstallTheme(shipped);
      expect(TomSecretsSpacing.s, 8);
      expect(TomSecretsSpacing.xl, 24);
      expect(
        tomSecretsTypeColour(TomSecretsEntryType.sshKey),
        const Color(0xFF5E35B1),
      );
      expect(
        tomSecretsStatusColour(TomSecretsStatus.warning),
        const Color(0xFFFF9800),
      );
      expect(tomSecretsMonospace(fontSize: 12).fontFamily, 'monospace');
      expect(
        tomSecretsTomTheme(Brightness.light).disabledStyle,
        TomStateStyle.disabled,
      );
    });

    test('names every value the fallbacks hold', () {
      // Each helper's fallback is the value the resource ships: an entry
      // missing from the file would show here as a value of null.
      for (final path in [
        'colorScheme.seed',
        'spacing.xxs',
        'spacing.xxl',
        'radius.card',
        'listTile.selectedAlpha',
        'chip.fontSize',
        'icon.sectionSize',
        'status.success',
        'typeColours.login',
        'monospace.fontFamily',
        'tomTheme.readonly.opacity',
      ]) {
        expect(shipped.value(Brightness.dark, path), isNotNull, reason: path);
      }
    });
  });

  group('an overrides file', () {
    final overridden = shipped.overlaidWith(
      tomSecretsThemeOverrides('''
        {
          "light": {"colorScheme": {"seed": "#FF6A1B9A"}},
          "shared": {
            "vaultPalette": ["#FF000080"],
            "typeColours": {"login": "#FF00FF00"},
            "spacing": {"s": 10}
          }
        }
      '''),
    );

    test('changes the seed and keeps the rest', () {
      final light = themeWith(overridden, Brightness.light);
      expect(
        light.colorScheme.primary,
        ColorScheme.fromSeed(seedColor: const Color(0xFF6A1B9A)).primary,
      );
      expect(light.textTheme.bodyMedium?.fontSize, 13);
      expect(
        themeWith(overridden, Brightness.dark).colorScheme,
        themeWith(shipped, Brightness.dark).colorScheme,
      );
    });

    test('changes a vault colour, a type colour and the spacing', () {
      tomSecretsInstallTheme(overridden);
      expect(tomSecretsVaultColour('primary'), const Color(0xFF000080));
      expect(
        tomSecretsTypeColour(TomSecretsEntryType.login),
        const Color(0xFF00FF00),
      );
      expect(TomSecretsSpacing.s, 10);
      expect(TomSecretsSpacing.m, 12);
    });

    test('that is no JSON object leaves the shipped theme', () {
      expect(tomSecretsThemeOverrides('not json'), isNull);
      expect(tomSecretsThemeOverrides('[1, 2]'), isNull);
      expect(shipped.overlaidWith(null), same(shipped));
    });
  });

  group('a missing entry', () {
    test('falls back to the value in code', () {
      final partial = TomThemeResources({
        'shared': {
          'spacing': {'m': 13},
        },
      });
      tomSecretsInstallTheme(partial);
      expect(TomSecretsSpacing.m, 13);
      expect(TomSecretsSpacing.l, 16);
      expect(tomSecretsSeed, const Color(0xFF2E6B5A));
      expect(
        tomSecretsStatusColour(TomSecretsStatus.success),
        const Color(0xFF4CAF50),
      );
      expect(
        tomSecretsTheme(Brightness.light).textTheme.titleSmall?.fontSize,
        12.5,
      );
    });
  });

  testWidgets('the root holds the theme\'s TomThemeScope', (tester) async {
    tomSecretsInstallTheme(
      shipped.overlaidWith({
        'shared': {
          'tomTheme': {
            'readonly': {'opacity': 0.4},
          },
        },
      }),
    );
    late double opacity;
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsAppResourcesRoot(
          scope: tomSecretsUiScope,
          app: () => Builder(
            builder: (context) {
              opacity = TomThemeScope.readonlyStyleOf(context).opacity;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(opacity, 0.4);
  });
}
