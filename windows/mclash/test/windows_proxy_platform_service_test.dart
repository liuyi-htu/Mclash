import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/models.dart';
import 'package:mclash/windows_proxy_platform_service.dart';

void main() {
  late Directory dataDir;
  late WindowsProxyPlatformService service;

  setUp(() async {
    dataDir = await Directory.systemTemp.createTemp('mclash-core-state-');
    await Directory(
      '${dataDir.path}${Platform.pathSeparator}profiles',
    ).create(recursive: true);
    service = WindowsProxyPlatformService(
        dataDir: dataDir.path,
        serviceProcessRunner: (_, args) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
  });

  tearDown(() async {
    await dataDir.delete(recursive: true);
  });

  Future<Map<String, dynamic>> readState() async {
    final file = File('${dataDir.path}${Platform.pathSeparator}settings.json');
    return Map<String, dynamic>.from(
      jsonDecode(await file.readAsString()) as Map,
    );
  }

  test('changing only network mode keeps the current profile', () async {
    final separator = Platform.pathSeparator;
    await File(
      '${dataDir.path}${separator}profiles${separator}selected.yaml',
    ).writeAsString('mixed-port: 7890\nproxies: []\n');
    await File('${dataDir.path}${separator}settings.json').writeAsString(
      jsonEncode(<String, dynamic>{
        'coreType': 'mihomo',
        'activeProfile': 'selected.yaml',
        'activeMihomoProfile': 'older.yaml',
      }),
    );

    await service.setCoreType(CoreType.mihomo);

    final state = await readState();
    expect(state['activeProfile'], 'selected.yaml');
    expect(state['activeMihomoProfile'], 'selected.yaml');
  });

  test('core resources display zero CPU and reset after a process restart',
      () async {
    var createdAt = 1;
    final service = WindowsProxyPlatformService(
      dataDir: dataDir.path,
      serviceProcessRunner: (_, __) async => ProcessResult(
        1,
        0,
        jsonEncode({
          'state': 'running',
          'memoryBytes': 64 * 1024 * 1024,
          'processCreatedAt': createdAt,
          'cpuTime100ns': 0,
        }),
        '',
      ),
    );

    expect(await service.getCoreResourceStats(),
        (memoryBytes: 64 * 1024 * 1024, cpuPercent: null));
    expect((await service.getCoreResourceStats()).cpuPercent, 0);
    createdAt++;
    expect((await service.getCoreResourceStats()).cpuPercent, isNull);
  });

  test('deleted default profile is not generated again', () async {
    final separator = Platform.pathSeparator;
    final runtime = File('${dataDir.path}${separator}config.yaml');
    final defaultProfile = File(
      '${dataDir.path}${separator}profiles${separator}default.yaml',
    );
    await runtime.writeAsString('mixed-port: 7890\nproxies: []\n');

    var profiles = await service.getConfigs();
    expect(profiles.map((profile) => profile.id), <String>['default.yaml']);
    expect(profiles.single.active, isTrue);

    profiles = await service.deleteConfig('default.yaml');
    expect(profiles, isEmpty);
    expect(await defaultProfile.exists(), isFalse);
    expect(await runtime.exists(), isFalse);
    var state = await readState();
    expect(state['defaultProfileDeleted'], isTrue);
    expect(state['activeProfile'], isNull);
    expect(state['activeMihomoProfile'], isNull);

    // Even if a runtime config appears again, changing modes must not recreate
    // the deleted generated profile.
    await runtime.writeAsString('mixed-port: 7890\nproxies: []\n');
    await service.setNetworkMode(NetworkMode.tun);
    await service.setCoreType(CoreType.mihomo);
    profiles = await service.getConfigs();

    expect(profiles, isEmpty);
    expect(await defaultProfile.exists(), isFalse);
    state = await readState();
    expect(state['defaultProfileDeleted'], isTrue);
  });

  test('deleting the active local profile selects the remaining profile',
      () async {
    final removed = File('${dataDir.path}\\profiles\\selected.yaml');
    final remaining = File('${dataDir.path}\\profiles\\remaining.yaml');
    final runtime = File('${dataDir.path}\\config.yaml');
    await removed.writeAsString('rules: ["MATCH,REJECT"]\n');
    await remaining.writeAsString('rules: ["MATCH,DIRECT"]\n');
    await runtime.writeAsString(await removed.readAsString());
    await File('${dataDir.path}\\settings.json').writeAsString(jsonEncode({
      'activeProfile': 'selected.yaml',
      'activeMihomoProfile': 'selected.yaml',
      'profileNames': {'selected.yaml': 'Selected', 'remaining.yaml': 'Keep'},
    }));

    final profiles = await service.deleteConfig('selected.yaml');

    expect(profiles.single.id, 'remaining.yaml');
    expect(profiles.single.active, isTrue);
    expect(await removed.exists(), isFalse);
    expect(await remaining.exists(), isTrue);
    expect(await runtime.readAsString(), contains('MATCH,DIRECT'));
    expect(await runtime.readAsString(), isNot(contains('MATCH,REJECT')));
    final state = await readState();
    expect(state['activeProfile'], 'remaining.yaml');
    expect(state['activeMihomoProfile'], 'remaining.yaml');
  });
}
