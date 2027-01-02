import 'interface_strings.dart';
import 'package:flutter/material.dart';
import '../core/core_connection_settings.dart';
import 'dialog_typography.dart';
import 'management_style.dart';
import 'settings_sheet.dart';

class CoreConnectionForm extends StatefulWidget {
  const CoreConnectionForm(
      {super.key, required this.initial, required this.onSave});
  final CoreConnectionSettings initial;
  final Future<void> Function(CoreConnectionSettings) onSave;
  @override
  State<CoreConnectionForm> createState() => _CoreConnectionFormState();
}

class _CoreConnectionFormState extends State<CoreConnectionForm> {
  late final _controller =
      TextEditingController(text: widget.initial.controller);
  late final _secret = TextEditingController(text: widget.initial.secret);
  late final _port = TextEditingController(text: '${widget.initial.mixedPort}');
  bool _saving = false;
  bool _showSecret = false;
  String? _error;
  @override
  void dispose() {
    _controller.dispose();
    _secret.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final settings = CoreConnectionSettings(
          controller: _controller.text.trim(),
          secret: _secret.text,
          mixedPort: int.tryParse(_port.text.trim()) ?? 0);
      settings.validate();
      await widget.onSave(settings);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: DialogTypography(
          child: SettingsSheetContent(
            title: UiText(
              '内核连接设置',
              style: pulseDialogTitleStyle(context),
            ),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    style: Theme.of(context).textTheme.bodyMedium,
                    controller: _controller,
                    enabled: !_saving,
                    autocorrect: false,
                    decoration: managementFieldDecoration(
                      context,
                      'external-controller',
                    ).copyWith(hintText: '127.0.0.1:9090'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    style: Theme.of(context).textTheme.bodyMedium,
                    controller: _secret,
                    enabled: !_saving,
                    obscureText: !_showSecret,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: managementFieldDecoration(
                      context,
                      'secret',
                    ).copyWith(
                      suffixIcon: IconButton(
                        onPressed: _saving
                            ? null
                            : () => setState(() => _showSecret = !_showSecret),
                        icon: Icon(
                          _showSecret ? Icons.visibility_off : Icons.visibility,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    style: Theme.of(context).textTheme.bodyMedium,
                    controller: _port,
                    enabled: !_saving,
                    keyboardType: TextInputType.number,
                    decoration: managementFieldDecoration(
                      context,
                      'mixed-port',
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    UiText(
                      _error!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.error,
                          ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              FilledButton(
                onPressed: _saving ? null : _save,
                child: UiText(_saving ? '正在保存…' : '保存'),
              ),
            ],
          ),
        ),
      );
}
