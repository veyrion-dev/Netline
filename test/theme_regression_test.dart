import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netline/theme.dart';

void main() {
  testWidgets('section title uses identity color, no debug underline',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: NLColors.build(Brightness.dark, 'ar'),
        home: const Material(
          type: MaterialType.transparency,
          child: SectionTitle('الخصوصية'),
        ),
      ),
    );
    final text = tester.widget<Text>(find.text('الخصوصية'));
    expect(text.style?.decoration, TextDecoration.none);
    expect(text.style?.color, NLColors.blueDark);
  });

  testWidgets('list glass card does not use BackdropFilter by default',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: NLColors.build(Brightness.dark, 'ar'),
        home: const GlassCard(child: Text('x')),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(RepaintBoundary), findsWidgets);
  });

  test('arabic font family is Tajawal', () {
    final theme = NLColors.build(Brightness.dark, 'ar');
    expect(theme.textTheme.bodyMedium?.fontFamily, 'Tajawal');
    expect(theme.textTheme.bodyMedium?.decoration, TextDecoration.none);
  });
}
