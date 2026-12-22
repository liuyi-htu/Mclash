import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/core/core_connection_settings.dart';
import 'package:mclash/shared/app_appearance.dart';
import 'package:mclash/shared/core_connection_form.dart';

void main() {
  testWidgets('save uses the calibrated blue and white text only in Miuix',
      (tester) async {
    for (final style in InterfaceStyle.values) {
      await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: style),
        home: Scaffold(
          body: CoreConnectionForm(
            initial: const CoreConnectionSettings(mixedPort: 17890),
            onSave: (_) async {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final save =
          tester.widget<FilledButton>(find.widgetWithText(FilledButton, '保存'));
      if (style == InterfaceStyle.miuix) {
        expect(
            save.style!.backgroundColor!.resolve({}), const Color(0xFF1E72E8));
        final foreground = save.style!.foregroundColor!.resolve({})!;
        expect(foreground, Colors.white);
        final background = save.style!.backgroundColor!.resolve({})!;
        expect(
            (foreground.computeLuminance() + .05) /
                (background.computeLuminance() + .05),
            greaterThanOrEqualTo(4.5));
        expect(save.style!.backgroundColor!.resolve({WidgetState.disabled}),
            isNot(const Color(0xFF1E72E8)));
      } else {
        expect(save.style, isNull);
      }
    }
  });

  testWidgets('edits all three values, masks secret, and saves only explicitly',
      (tester) async {
    CoreConnectionSettings? saved;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => CoreConnectionForm(
                            initial:
                                const CoreConnectionSettings(mixedPort: 17890),
                            onSave: (value) async => saved = value)),
                    child: const Text('打开'))))));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '0.0.0.0:9191');
    await tester.enterText(fields.at(1), 'local-test-secret');
    await tester.enterText(fields.at(2), '7891');
    expect(tester.widget<TextField>(fields.at(1)).obscureText, true);
    expect(saved, isNull);
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved!.controller, '0.0.0.0:9191');
    expect(saved!.secret, 'local-test-secret');
    expect(saved!.mixedPort, 7891);
    expect(find.byType(CoreConnectionForm), findsNothing);
  });
}
