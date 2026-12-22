import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/core/models.dart';
import 'package:mclash/shared/app_appearance.dart';
import 'package:mclash/shared/subscription_management_page.dart';

const profile = ConfigProfile(
  id: 'test',
  name: '测试',
  type: 'subscription',
  active: false,
  exists: true,
  updatedAt: 0,
  url: 'https://example.org/a\nhttps://example.org/b',
  subscriptionNames: {
    'https://example.org/a': '机场甲',
    'https://example.org/b': '机场乙'
  },
);

void main() {
  testWidgets('only Miuix uses per-quota colors and fills unlimited quota',
      (tester) async {
    tester.view.physicalSize = const Size(600, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const trafficProfile = ConfigProfile(
      id: 'traffic',
      name: '流量',
      type: 'subscription',
      active: false,
      exists: true,
      updatedAt: 0,
      url: 'https://example.org/empty\nhttps://example.org/low\n'
          'https://example.org/medium\nhttps://example.org/high\n'
          'https://example.org/unlimited\nhttps://example.org/unknown',
      subscriptionInfos: {
        'https://example.org/empty': 'upload=0;download=100;total=100',
        'https://example.org/low': 'upload=0;download=80;total=100',
        'https://example.org/medium': 'upload=0;download=50;total=100',
        'https://example.org/high': 'upload=0;download=20;total=100',
        'https://example.org/unlimited': 'total=0',
      },
    );

    Future<void> show(ThemeData theme) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SubscriptionManagementPage(
            profile: trafficProfile,
            proxyRunning: false,
            onEdit: (current, _) async => current,
            onReorder: (current, _) async => current,
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    final bars = find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == '剩余流量');
    for (final brightness in Brightness.values) {
      final theme = buildPulseTheme(brightness, style: InterfaceStyle.miuix);
      await show(theme);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(bars, findsNWidgets(5));
      expect(
          tester.widgetList<Semantics>(bars).map((bar) => bar.properties.value),
          ['0%', '20%', '50%', '80%', '100%']);
      expect(find.textContaining('剩余流量：不限量'), findsOneWidget);
      expect(find.textContaining('剩余流量：未提供'), findsOneWidget);

      const fractions = [0.0, .2, .5, .8, 1.0];
      for (var index = 0; index < fractions.length; index++) {
        final bar = bars.at(index);
        final clip = find.descendant(
          of: bar,
          matching: find.byWidgetPredicate(
              (widget) => widget is ClipRRect && widget.clipper != null),
        );
        final size = tester.getSize(clip);
        final bounds = tester.widget<ClipRRect>(clip).clipper!.getClip(size);
        expect(bounds.width / size.width, closeTo(fractions[index], .001));

        final fill = tester
            .widget<ColoredBox>(find.descendant(
              of: clip,
              matching: find.byType(ColoredBox),
            ))
            .color;
        final red = brightness == Brightness.dark
            ? const Color(0xFFF56B70)
            : const Color(0xFFB72937);
        final orange = brightness == Brightness.dark
            ? const Color(0xFFF3A052)
            : const Color(0xFFA8540D);
        const green = Color(0xFF36A269);
        expect(fill, [red, red, orange, green, green][index]);
        final track = tester
            .widget<ColoredBox>(find
                .descendant(
                  of: bar,
                  matching: find.byType(ColoredBox),
                )
                .first)
            .color
            .computeLuminance();
        final luminance = fill.computeLuminance();
        final ratio = luminance > track
            ? (luminance + .05) / (track + .05)
            : (track + .05) / (luminance + .05);
        expect(ratio, greaterThanOrEqualTo(3));
      }
    }

    await show(buildPulseTheme(Brightness.light));
    expect(bars, findsNothing);
    expect(
        tester
            .widgetList<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator))
            .map((bar) => bar.value),
        [0, .2, .5, .8]);
  });

  testWidgets('airport link opens the website for its card', (tester) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final launches = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      launches.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final current = ConfigProfile.fromMap({
      'id': profile.id,
      'name': profile.name,
      'type': profile.type,
      'url': '${profile.url}\nhttps://downloads.example/api?token=private',
      'subscriptionWebsites': {
        'https://example.org/a': 'https://airport-a.example/account',
        'https://example.org/b': 'https://airport-b.example/',
        'https://downloads.example/api?token=private': 'file:///local',
      },
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SubscriptionManagementPage(
          profile: current,
          proxyRunning: false,
          onEdit: (_, __) async => throw StateError('Unexpected edit'),
          onReorder: (current, order) async => current,
          onUpdate: (_, __) async => throw StateError('Unexpected update'),
        ),
      ),
    ));

    final updates = find.byTooltip('更新机场');
    final websites = find.byTooltip('打开机场官网');
    expect(websites, findsNWidgets(2));
    expect(tester.getCenter(websites.at(1)).dx,
        greaterThan(tester.getCenter(updates.at(1)).dx));
    expect(tester.getCenter(websites.at(1)).dy,
        tester.getCenter(updates.at(1)).dy);
    final fallback = find.byTooltip('打开订阅域名');
    expect(fallback, findsOneWidget);

    await tester.tap(websites.at(1));
    await tester.tap(websites.first);
    await tester.tap(fallback);
    await tester.pumpAndSettle();
    expect(launches.map((call) => call.method), ['launch', 'launch', 'launch']);
    expect(launches.map((call) => call.arguments['url']), [
      'https://airport-b.example/',
      'https://airport-a.example/account',
      'https://downloads.example',
    ]);
    expect(launches.every((call) => call.arguments['useWebView'] == false),
        isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'only updating airport shows progress and failed update can retry',
      (tester) async {
    final pending = Completer<ConfigProfile?>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SubscriptionManagementPage(
      profile: profile,
      proxyRunning: false,
      onEdit: (current, link) async => current,
      onReorder: (current, order) async => current,
      onDelete: (current, link) async => current,
      onUpdate: (current, link) async {
        expect(link, 'https://example.org/b');
        calls++;
        return calls == 1 ? pending.future : current;
      },
    ))));
    await tester.tap(find.byTooltip('更新机场').last);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
        find.descendant(
            of: find.byTooltip('更新机场').first,
            matching: find.byType(CircularProgressIndicator)),
        findsNothing);
    for (final button in tester
        .widgetList<IconButton>(find.byType(IconButton))
        .where((button) => button.tooltip == '删除机场')) {
      expect(button.onPressed, isNull);
    }
    pending.completeError(StateError('更新失败'));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('更新失败'), findsOneWidget);
    await tester.tap(find.byTooltip('更新机场').last);
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.textContaining('更新失败'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'progress pauses beneath update confirmation and clears on dismiss',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                    body: SubscriptionManagementPage(
                  profile: profile,
                  proxyRunning: false,
                  onEdit: (current, link) async => current,
                  onReorder: (current, order) async => current,
                  onUpdate: (current, link) async {
                    await showDialog<void>(
                        context: context,
                        builder: (context) =>
                            const AlertDialog(title: Text('已更新')));
                    return current;
                  },
                )))));
    await tester.tap(find.byTooltip('更新机场').first);
    await tester.pumpAndSettle();
    expect(find.text('已更新'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
