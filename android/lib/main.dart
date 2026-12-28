import 'shared/interface_strings.dart';
import 'shared/pulse_icons.dart';
import 'shared/page_visibility.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'shared/app_appearance.dart';
import 'pages/home_page.dart';
import 'shared/window_safe_area.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerPulseIconLicenses();
  runApp(const MclashApp());
}

class MclashApp extends StatefulWidget {
  const MclashApp({super.key, this.initialStyle});

  final InterfaceStyle? initialStyle;

  @override
  State<MclashApp> createState() => _MclashAppState();
}

class _MclashAppState extends State<MclashApp> with WidgetsBindingObserver {
  final _appearance = AppearanceController();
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
    } else {
      _appearance.load();
    }
    _appearance.refreshSystemColor();
    _appearance.refreshSystemFontSupport();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppearanceController.systemColorChannel.setMethodCallHandler(null);
    _appearance.dispose();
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
