import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final theme = darkTheme();

  /// Every style the theme hands out, by the name a failure should say.
  Map<String, TextStyle?> stylesOf(TextTheme text) => {
    'displayLarge': text.displayLarge,
    'displayMedium': text.displayMedium,
    'displaySmall': text.displaySmall,
    'headlineLarge': text.headlineLarge,
    'headlineMedium': text.headlineMedium,
    'headlineSmall': text.headlineSmall,
    'titleLarge': text.titleLarge,
    'titleMedium': text.titleMedium,
    'titleSmall': text.titleSmall,
    'bodyLarge': text.bodyLarge,
    'bodyMedium': text.bodyMedium,
    'bodySmall': text.bodySmall,
    'labelLarge': text.labelLarge,
    'labelMedium': text.labelMedium,
    'labelSmall': text.labelSmall,
  };

  test('every style the theme carries is in the app font', () {
    for (final style in stylesOf(theme.textTheme).entries) {
      if (style.value == null) continue;
      expect(
        style.value!.fontFamily,
        'Inter',
        reason: '${style.key} would be shown in the platform font',
      );
    }
  });

  // A button's style replaces the text around it, so one that names no font
  // is drawn in whatever the platform falls back to.
  testWidgets('every button’s words are in the app font', (tester) async {
    void press() {}
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Column(
          children: [
            FilledButton(onPressed: press, child: const Text('filled')),
            OutlinedButton(onPressed: press, child: const Text('outlined')),
            TextButton(onPressed: press, child: const Text('text')),
            MenuItemButton(onPressed: press, child: const Text('menu')),
          ],
        ),
      ),
    );
    for (final words in ['filled', 'outlined', 'text', 'menu']) {
      final shown = tester.widget<RichText>(
        find.descendant(of: find.text(words), matching: find.byType(RichText)),
      );
      expect(shown.text.style?.fontFamily, 'Inter', reason: words);
    }
  });

  test('the sizes the app reads by are the ones it sets', () {
    final text = theme.textTheme;
    expect(text.titleMedium?.fontSize, 18);
    expect(text.bodyMedium?.fontSize, 14);
    expect(text.bodySmall?.fontSize, 13);
    expect(text.labelSmall?.fontSize, 12);
    expect(text.labelSmall?.color, text.bodySmall?.color);
  });

  test('accent and button labels contrast with their backgrounds', () {
    double contrast(Color a, Color b) {
      final first = a.computeLuminance();
      final second = b.computeLuminance();
      return first > second
          ? (first + 0.05) / (second + 0.05)
          : (second + 0.05) / (first + 0.05);
    }

    final colors = theme.colorScheme;
    for (final surface in [
      colors.surface,
      colors.surfaceContainerLowest,
      colors.surfaceContainerHighest,
      colors.secondaryContainer,
    ]) {
      expect(contrast(colors.primary, surface), greaterThanOrEqualTo(4.5));
      expect(
        contrast(colors.onSurfaceVariant, surface),
        greaterThanOrEqualTo(4.5),
      );
    }
    expect(
      contrast(colors.primary, colors.onPrimary),
      greaterThanOrEqualTo(4.5),
    );
    for (final style in [theme.filledButtonTheme.style!]) {
      expect(
        contrast(
          style.foregroundColor!.resolve({})!,
          style.backgroundColor!.resolve({})!,
        ),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  test('the reading card is a page on the window, not a hole in it', () {
    final colors = theme.colorScheme;
    expect(
      colors.surfaceContainerLowest.computeLuminance(),
      greaterThan(colors.surface.computeLuminance()),
    );
  });

  test('moves and evaluations stay monospaced', () {
    expect(monoText.fontFamily, 'SourceCodePro');
  });
}
