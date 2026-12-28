import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/app_appearance.dart';
import 'package:mclash/shared/single_page_config.dart';
import 'package:mclash/shared/single_page_screen.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'SinglePageScreen keeps readable status bar style in $brightness with translucent bars',
      (tester) async {
        final controller = AppearanceController();
        controller.preview(
          style: InterfaceStyle.singlePage,
          translucentBars: true,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          AppearanceScope(
            controller: controller,
            child: MaterialApp(
              theme: controller.themeFor(brightness),
              home: SinglePageScreen(
                config: SinglePageConfig(
                  profileId: 'p1',
                  categories: const [
                    SinglePageCategory(index: 0, label: '自定义', nodes: []),
                  ],
                  addButton: const SizedBox.shrink(),
                  management: const [],
                  onRefresh: () async {},
                ),
                settings: const SizedBox.shrink(),
                activeIndex: 0,
                running: false,
                status: '未启动',
                groupLabel: '国外',
                actions: const [],
                onRefresh: () async {},
                onCategory: (_) {},
                nodeBuilder: (_, __) => const SizedBox.shrink(),
              ),
            ),
          ),
        );

        final appBar = tester.widget<AppBar>(find.byType(AppBar));
        final expectedIconBrightness =
            brightness == Brightness.dark ? Brightness.light : Brightness.dark;
        final style = appBar.systemOverlayStyle;
        expect(style, isNotNull);
        expect(style!.statusBarColor, Colors.transparent);
        expect(style.statusBarIconBrightness, expectedIconBrightness);
        expect(style.statusBarBrightness, brightness);
        expect(style.systemStatusBarContrastEnforced, isFalse);

        final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find
              .descendant(
                of: find.byType(AppBar),
                matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
              )
              .first,
        );
        expect(region.value.statusBarColor, Colors.transparent);
        expect(region.value.statusBarIconBrightness, expectedIconBrightness);
      },
    );
  }
}
