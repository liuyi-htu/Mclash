import 'shared/interface_strings.dart';
import 'shared/pulse_icons.dart';
import 'shared/page_visibility.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'shared/app_appearance.dart';
import 'pages/home_page.dart';
import 'shared/window_safe_area.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerPulseIconLicenses();
  final appearance = AppearanceController();
  await Future.wait([
    appearance.load(),
    appearance.refreshSystemColor(),
    appearance.refreshSystemFontSupport(),
  ]).timeout(const Duration(milliseconds: 500), onTimeout: () => const []);
  runApp(MclashApp(initialAppearance: appearance));
}

class MclashApp extends StatefulWidget {
  const MclashApp({
    super.key,
    this.initialStyle,
    this.initialAppearance,
  });

  final InterfaceStyle? initialStyle;
  final AppearanceController? initialAppearance;

  @override
  State<MclashApp> createState() => _MclashAppState();
}

class _MclashAppState extends State<MclashApp> with WidgetsBindingObserver {
  late final AppearanceController _appearance =
      widget.initialAppearance ?? AppearanceController();
  bool get _ownsAppearance => widget.initialAppearance == null;
  @override
  void initState() {
    super.initState();
    AppearanceController.systemColorChannel.setMethodCallHandler((call) async {
      if (call.method == 'systemAccentChanged') {
        await _appearance.refreshSystemColor();
      } else if (call.method == 'systemFontsChanged') {
        await _appearance.refreshSystemFontSupport();
      }
    });
    WidgetsBinding.instance.addObserver(this);
    if (widget.initialStyle case final style?) {
      _appearance.preview(style: style);
    } else if (_ownsAppearance) {
      _appearance.load();
    }
    if (_ownsAppearance) {
      _appearance.refreshSystemColor();
      _appearance.refreshSystemFontSupport();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppearanceController.systemColorChannel.setMethodCallHandler(null);
    if (_ownsAppearance) _appearance.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appearance.refreshSystemColor();
      _appearance.refreshSystemFontSupport();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _appearance,
        builder: (context, _) => AppearanceScope(
            controller: _appearance,
            child: MaterialApp(
              title: 'Mclash',
              navigatorObservers: [vpnRouteObserver],
              locale: _appearance.interfaceLocale,
              supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              debugShowCheckedModeBanner: false,
              themeMode: _appearance.themeMode,
              theme: _appearance.themeFor(Brightness.light),
              darkTheme: _appearance.themeFor(Brightness.dark),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                    textScaler:
                        AppearanceTextScaler(MediaQuery.textScalerOf(context))),
                child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: pulseSystemOverlayStyle(Theme.of(context).brightness),
                  child: InterfaceLanguageScope(
                    child: WindowSafeArea(child: child!),
                  ),
                ),
              ),
              home: const HomePage(),
            )),
      );
}
