import 'package:flutter/material.dart';

/// Editable health checks; constructing this form never mutates saved settings.
class GroupHealthSettings {
  GroupHealthSettings(Map<String, dynamic>? initial)
      : url = initial?['url'] as String? ??
            (initial?['name'] == '🚀 国内' ? domesticUrl : foreignUrl),
        interval = '${initial?['interval'] ?? 300}',
        timeout = '${initial?['timeout'] ?? 5000}',
        tolerance = '${initial?['tolerance'] ?? 50}',
        lazy = initial?['lazy'] as bool? ?? true,
        strategy = initial?['strategy'] as String? ?? 'consistent-hashing',
        periodic = (initial?['interval'] as num? ?? 0) > 0,
        statusEdited = initial?.containsKey('expected-status') ?? false {
    expectedStatus =
        initial?['expected-status']?.toString() ?? defaultStatus(url);
  }
  static const domesticUrl = 'http://connect.rom.miui.com/generate_204';
  static const foreignUrl = 'https://www.gstatic.com/generate_204';
  static String defaultStatus(String url) => [
        domesticUrl,
        foreignUrl,
        'http://www.gstatic.com/generate_204'
      ].contains(url.trim())
          ? '204'
          : '';
  String url, interval, timeout, tolerance, strategy;
  late String expectedStatus;
  bool lazy, periodic, statusEdited;
  bool active(String type) => type != 'select' || periodic;
  void changeUrl(String value) {
    url = value;
    if (!statusEdited) expectedStatus = defaultStatus(value);
  }

  static bool validStatus(String text) =>
      text.trim().isEmpty ||
      text.trim() == '*' ||
      text.trim().split('/').every((part) {
        final bounds = part.split('-');
        if (bounds.length > 2) return false;
        final numbers = bounds.map(int.tryParse).toList();
        return numbers.every((n) => n != null && n >= 100 && n <= 599) &&
            (numbers.length == 1 || numbers.first! <= numbers.last!);
      });
  String? validate(String type) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      return '请填写有效的测速地址';
    }
    if (active(type)) {
      final seconds = int.tryParse(interval);
      if (seconds == null ||
          seconds < 0 ||
          (type == 'select' && seconds == 0)) {
        return '请填写有效的检测间隔';
      }
      final millis = int.tryParse(timeout);
      if (millis == null || millis <= 0) return '检测超时必须大于 0';
      if (!validStatus(expectedStatus)) {
        return '期望状态码格式无效，例如 204、200/204 或 200-299';
      }
    }
    if (type == 'url-test' &&
        (int.tryParse(tolerance) == null || int.parse(tolerance) < 0)) {
      return '切换容差不能小于 0';
    }
    return null;
  }

  void apply(Map<String, dynamic> group, String type) {
    group['url'] = url.trim();
    group['interval'] = type == 'select' && !periodic ? 0 : int.parse(interval);
    // Retain hidden manual-group checks; they can be enabled again later.
    if (active(type)) {
      group['timeout'] = int.parse(timeout);
      group['lazy'] = lazy;
      if (expectedStatus.trim().isEmpty) {
        group.remove('expected-status');
      } else {
        group['expected-status'] = expectedStatus.trim();
      }
    }
    if (type == 'url-test') {
      group['tolerance'] = int.parse(tolerance);
    } else {
      group.remove('tolerance');
    }
    if (type == 'load-balance') {
      group['strategy'] = strategy;
    } else {
      group.remove('strategy');
    }
  }
}

class GroupHealthFields extends StatefulWidget {
  const GroupHealthFields(
      {super.key, required this.settings, required this.type});
  final GroupHealthSettings settings;
  final String type;
  @override
  State<GroupHealthFields> createState() => _GroupHealthFieldsState();
}

class _GroupHealthFieldsState extends State<GroupHealthFields> {
  late final TextEditingController statusController;
  @override
  void initState() {
    super.initState();
    statusController =
        TextEditingController(text: widget.settings.expectedStatus);
  }

  @override
  void dispose() {
    statusController.dispose();
    super.dispose();
  }

  Widget field(String label, String value, ValueChanged<String> change,
          {bool number = false, Key? key}) =>
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: TextFormField(
          key: key ?? ValueKey(label),
          initialValue: value,
          keyboardType: number ? TextInputType.number : TextInputType.text,
          decoration: InputDecoration(
              labelText: label, border: const OutlineInputBorder()),
          onChanged: change,
        ),
      );
  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final type = widget.type;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      field(
          '测速地址',
          s.url,
          (v) => setState(() {
                s.changeUrl(v);
                if (!s.statusEdited) statusController.text = s.expectedStatus;
              })),
      if (type == 'select')
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('定时检测'),
          value: s.periodic,
          onChanged: (v) => setState(() {
            s.periodic = v;
            if (v && (int.tryParse(s.interval) ?? 0) <= 0) s.interval = '300';
          }),
        ),
      if (s.active(type))
        field('检测间隔（秒）', s.interval, (v) => s.interval = v,
            number: true, key: const ValueKey('health-interval')),
      if (type == 'url-test')
        field('切换容差（毫秒）', s.tolerance, (v) => s.tolerance = v,
            number: true, key: const ValueKey('health-tolerance')),
      if (type == 'load-balance')
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: DropdownButtonFormField<String>(
            // Flutter 3.32 CI compatibility.
            // ignore: deprecated_member_use
            value: s.strategy,
            decoration: const InputDecoration(
                labelText: '均衡策略', border: OutlineInputBorder()),
            items: {
              'consistent-hashing',
              'round-robin',
              'sticky-sessions',
              s.strategy
            }.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) => s.strategy = v!,
          ),
        ),
      if (s.active(type))
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('高级设置'),
          children: [
            field('检测超时（毫秒）', s.timeout, (v) => s.timeout = v, number: true),
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('懒检测'),
                value: s.lazy,
                onChanged: (v) => setState(() => s.lazy = v)),
            Padding(
                padding: const EdgeInsets.only(top: 10),
                child: TextField(
                    controller: statusController,
                    decoration: const InputDecoration(
                        labelText: '期望状态码（留空不限）', border: OutlineInputBorder()),
                    onChanged: (v) {
                      s.statusEdited = true;
                      s.expectedStatus = v;
                    })),
          ],
        ),
    ]);
  }
}
