import 'package:mclash/shared/config_menu_settings.dart';

export 'package:mclash/shared/config_menu_settings.dart' show ConfigMenuAction;

class ConfigMenuTestPreferences extends ConfigMenuPreferences {
  ConfigMenuTestPreferences({required Set<ConfigMenuAction> show})
      : _hidden = ConfigMenuAction.defaultHidden.difference(show);

  final Set<ConfigMenuAction> _hidden;

  @override
  Future<Set<ConfigMenuAction>> load() async => _hidden;
}
