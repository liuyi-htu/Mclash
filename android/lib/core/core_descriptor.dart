const defaultCoreDownloadUrl =
    'https://github.com/MetaCubeX/mihomo/releases/latest';
const defaultCoreMirrorUrl = 'https://v6.gh-proxy.org/';
const allRootProxyModes = ['tproxy', 'tun'];
const allRootTunStacks = ['mips', 'mixed', 'system', 'gvisor'];
const reservedCoreFileNames = {
  'entry.json',
  'entry.yaml',
  'active',
  'previous',
  'selected_core',
  'previous_core',
  'registry',
  'descriptors',
  'verified',
  'download.bin',
  'core.exec',
  'runtime.yaml',
  'supervisor.sh',
  'ready',
  'stop',
};

class CoreDependency {
  const CoreDependency({
    required this.fileName,
    String? label,
    this.downloadUrl = '',
    this.expectedSha256 = '',
    this.requiredForModes = const [],
    this.requiredForTunStacks = const [],
    this.requireSharedObject = true,
    this.require16kAlignment = true,
  }) : label = (label == null || label == '') ? fileName : label;

  final String fileName;
  final String label;
  final String downloadUrl;
  final String expectedSha256;
  final List<String> requiredForModes;
  final List<String> requiredForTunStacks;
  final bool requireSharedObject;
  final bool require16kAlignment;

  factory CoreDependency.fromMap(Map<Object?, Object?> map) {
    final fileName = map['fileName']?.toString().trim() ?? '';
    final label = map['label']?.toString().trim() ?? '';
    return CoreDependency(
      fileName: fileName,
      label: label.isEmpty ? fileName : label,
      downloadUrl: map['downloadUrl']?.toString().trim() ?? '',
      expectedSha256: map['expectedSha256']?.toString().trim() ?? '',
      requiredForModes: (map['requiredForModes'] as Iterable<Object?>?)
              ?.map((e) => e.toString().trim().toLowerCase())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const [],
      requiredForTunStacks: (map['requiredForTunStacks'] as Iterable<Object?>?)
              ?.map((e) => e.toString().trim().toLowerCase())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const [],
      requireSharedObject: map['requireSharedObject'] as bool? ?? true,
      require16kAlignment: map['require16kAlignment'] as bool? ?? true,
    );
  }

  Map<String, Object> toMap() => {
        'fileName': fileName,
        'label': label.isEmpty ? fileName : label,
        'downloadUrl': downloadUrl.trim(),
        'expectedSha256': expectedSha256.trim(),
        'requiredForModes': requiredForModes,
        'requiredForTunStacks': requiredForTunStacks,
        'requireSharedObject': requireSharedObject,
        'require16kAlignment': require16kAlignment,
      };
}

class CoreCapabilities {
  const CoreCapabilities({
    this.supportedProxyModes = allRootProxyModes,
    this.supportedTunStacks = allRootTunStacks,
    this.supportsIpv6 = true,
    this.supportsConfigTest = true,
    this.supportsVersionFlag = true,
    this.supportsControlApi = true,
  });

  /// Conservative defaults for newly added custom cores.
  static const CoreCapabilities customDefault = CoreCapabilities(
    supportedProxyModes: ['tproxy'],
    supportedTunStacks: [],
    supportsIpv6: false,
    supportsConfigTest: true,
    supportsVersionFlag: true,
    supportsControlApi: false,
  );

  final List<String> supportedProxyModes;
  final List<String> supportedTunStacks;
  final bool supportsIpv6;
  final bool supportsConfigTest;
  final bool supportsVersionFlag;
  final bool supportsControlApi;

  String get modeSummary =>
      supportedProxyModes.map((m) => m.toUpperCase()).join(' / ');

  factory CoreCapabilities.fromMap(
    Map<Object?, Object?>? map, {
    bool conservative = false,
  }) {
    final fallback = conservative ? customDefault : const CoreCapabilities();
    if (map == null) return fallback;
    final modes = (map['supportedProxyModes'] as Iterable<Object?>?)
            ?.map((e) => e.toString().trim().toLowerCase())
            .where((e) => e.isNotEmpty)
            .toList() ??
        fallback.supportedProxyModes;
    final stacks = (map['supportedTunStacks'] as Iterable<Object?>?)
            ?.map((e) => e.toString().trim().toLowerCase())
            .where((e) => e.isNotEmpty)
            .toList() ??
        (modes.contains('tun')
            ? fallback.supportedTunStacks
            : const <String>[]);
    return CoreCapabilities(
      supportedProxyModes: modes.isEmpty ? fallback.supportedProxyModes : modes,
      supportedTunStacks: stacks,
      supportsIpv6: map['supportsIpv6'] as bool? ?? fallback.supportsIpv6,
      supportsConfigTest:
          map['supportsConfigTest'] as bool? ?? fallback.supportsConfigTest,
      supportsVersionFlag:
          map['supportsVersionFlag'] as bool? ?? fallback.supportsVersionFlag,
      supportsControlApi:
          map['supportsControlApi'] as bool? ?? fallback.supportsControlApi,
    );
  }

  Map<String, Object> toMap() => {
        'supportedProxyModes': supportedProxyModes,
        'supportedTunStacks': supportedTunStacks,
        'supportsIpv6': supportsIpv6,
        'supportsConfigTest': supportsConfigTest,
        'supportsVersionFlag': supportsVersionFlag,
        'supportsControlApi': supportsControlApi,
      };
}

bool isPrereleaseVersion(String? version) {
  final text = version?.trim() ?? '';
  if (text.isEmpty ||
      text == '未安装' ||
      text == '版本未知' ||
      text == '不支持 -v 检测' ||
      text == '内置' ||
      text == 'unknown') {
    return false;
  }
  return RegExp(
    r'\d+\.\d+\.\d+-[0-9A-Za-z.-]+|(?:^|[\s._-])(?:alpha|beta|rc|pre|preview|dev|nightly|canary)(?:[\s._-]*\d*)?(?:$|[\s._-])',
    caseSensitive: false,
  ).hasMatch(text);
}

class CoreVerifiedCapabilities {
  const CoreVerifiedCapabilities({
    this.checked = false,
    this.elfAbiOk,
    this.versionFlagOk,
    this.configTestOk,
    this.controlApiOk,
    this.detectedVersion = '',
    this.detectedKind = '',
    this.detectedPrerelease,
    this.dependenciesOk = const {},
    this.checkedAtMillis = 0,
    this.notes = const [],
  });

  final bool checked;
  final bool? elfAbiOk;
  final bool? versionFlagOk;
  final bool? configTestOk;
  final bool? controlApiOk;
  final String detectedVersion;
  final String detectedKind;
  final bool? detectedPrerelease;
  final Map<String, bool> dependenciesOk;
  final int checkedAtMillis;
  final List<String> notes;

  factory CoreVerifiedCapabilities.fromMap(Map<Object?, Object?>? map) {
    if (map == null) return const CoreVerifiedCapabilities();
    final depsRaw = map['dependenciesOk'] as Map<Object?, Object?>?;
    return CoreVerifiedCapabilities(
      checked: map['checked'] as bool? ?? false,
      elfAbiOk: map['elfAbiOk'] as bool?,
      versionFlagOk: map['versionFlagOk'] as bool?,
      configTestOk: map['configTestOk'] as bool?,
      controlApiOk: map['controlApiOk'] as bool?,
      detectedVersion: map['detectedVersion']?.toString() ?? '',
      detectedKind: map['detectedKind']?.toString() ?? '',
      detectedPrerelease: map['detectedPrerelease'] as bool?,
      dependenciesOk: {
        if (depsRaw != null)
          for (final entry in depsRaw.entries)
            entry.key.toString(): entry.value == true,
      },
      checkedAtMillis: (map['checkedAtMillis'] as num?)?.toInt() ?? 0,
      notes: (map['notes'] as Iterable<Object?>?)
              ?.map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const [],
    );
  }
}

class CoreCompatibilityReport {
  const CoreCompatibilityReport({
    this.compatible = true,
    this.blockingIssues = const [],
    this.warnings = const [],
    this.missingDependencies = const [],
    this.declaredCapabilities,
    this.verifiedCapabilities = const CoreVerifiedCapabilities(),
  });

  final bool compatible;
  final List<String> blockingIssues;
  final List<String> warnings;
  final List<String> missingDependencies;
  final CoreCapabilities? declaredCapabilities;
  final CoreVerifiedCapabilities verifiedCapabilities;

  factory CoreCompatibilityReport.fromMap(Map<Object?, Object?>? map) {
    if (map == null) return const CoreCompatibilityReport();
    List<String> list(String key) =>
        (map[key] as Iterable<Object?>?)
            ?.map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList() ??
        const [];
    return CoreCompatibilityReport(
      compatible: map['compatible'] as bool? ?? true,
      blockingIssues: list('blockingIssues'),
      warnings: list('warnings'),
      missingDependencies: list('missingDependencies'),
      declaredCapabilities: map['declaredCapabilities'] is Map
          ? CoreCapabilities.fromMap(
              map['declaredCapabilities'] as Map<Object?, Object?>,
            )
          : null,
      verifiedCapabilities: CoreVerifiedCapabilities.fromMap(
        map['verifiedCapabilities'] as Map<Object?, Object?>?,
      ),
    );
  }
}

class CoreDescriptor {
  const CoreDescriptor({
    required this.id,
    String? displayName,
    this.executableName = '',
    this.bundled = false,
    this.versionRegex = '',
    this.updateChannelUrl = '',
    this.githubReleaseRepo = '',
    this.releaseAssetTemplate = '',
    this.includePrereleases = false,
    this.mirrorUrl = defaultCoreMirrorUrl,
    this.useMirror = true,
    this.dependencies = const [],
    this.capabilities = CoreCapabilities.customDefault,
    this.installed = false,
    this.active = false,
    this.currentVersion = '未安装',
    this.latestCheckedVersion,
    this.installedDependencies = const {},
    this.verifiedCapabilities = const CoreVerifiedCapabilities(),
    this.compatibility = const CoreCompatibilityReport(),
  }) : displayName =
            (displayName == null || displayName == '') ? id : displayName;

  final String id;
  final String displayName;
  final String executableName;
  final bool bundled;
  final String versionRegex;
  final String updateChannelUrl;
  final String githubReleaseRepo;
  final String releaseAssetTemplate;
  final bool includePrereleases;
  final String mirrorUrl;
  final bool useMirror;
  final List<CoreDependency> dependencies;
  final CoreCapabilities capabilities;
  final bool installed;
  final bool active;
  final String currentVersion;
  final String? latestCheckedVersion;
  final Map<String, bool> installedDependencies;
  final CoreVerifiedCapabilities verifiedCapabilities;
  final CoreCompatibilityReport compatibility;

  bool get isInstalledPrerelease {
    if (!installed) return false;
    if (verifiedCapabilities.detectedPrerelease != null) {
      return verifiedCapabilities.detectedPrerelease!;
    }
    return isPrereleaseVersion(currentVersion);
  }

  static String defaultExecutableName(String id) {
    final normalized = id.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '_');
    return 'lib$normalized.so';
  }

  /// Built-in default core (Rust mclash) declared as ordinary descriptor data.
  factory CoreDescriptor.bundledDefault({bool active = true}) => CoreDescriptor(
        id: 'mclash',
        displayName: 'mclash',
        executableName: 'libmclash.so',
        bundled: true,
        updateChannelUrl: 'https://github.com/liuyi-htu/mclash-core/releases',
        githubReleaseRepo: 'liuyi-htu/mclash-core',
        releaseAssetTemplate: 'mclash-android-{arch}-{version}.gz',
        includePrereleases: true,
        mirrorUrl: defaultCoreMirrorUrl,
        useMirror: true,
        capabilities: const CoreCapabilities(
          supportedProxyModes: ['tproxy', 'tun'],
          supportedTunStacks: ['mips', 'mixed', 'system'],
          supportsIpv6: true,
          supportsConfigTest: true,
          supportsVersionFlag: true,
          supportsControlApi: true,
        ),
        installed: true,
        active: active,
        currentVersion: '内置',
      );

  /// Editable, downloadable preset for official Mihomo (not bundled in APK).
  static const CoreDescriptor mihomoPreset = CoreDescriptor(
    id: 'mihomo',
    displayName: 'mihomo',
    executableName: 'libmihomo.so',
    bundled: false,
    updateChannelUrl: defaultCoreDownloadUrl,
    githubReleaseRepo: 'MetaCubeX/mihomo',
    releaseAssetTemplate: 'mihomo-android-{arch}-{version}.gz',
    includePrereleases: false,
    mirrorUrl: defaultCoreMirrorUrl,
    useMirror: true,
    dependencies: [],
    capabilities: CoreCapabilities(),
  );

  /// Rust mclash preset template (matches built-in default descriptor).
  static const CoreDescriptor mclashPreset = CoreDescriptor(
    id: 'mclash',
    displayName: 'mclash',
    executableName: 'libmclash.so',
    bundled: true,
    updateChannelUrl: 'https://github.com/liuyi-htu/mclash-core/releases',
    githubReleaseRepo: 'liuyi-htu/mclash-core',
    releaseAssetTemplate: 'mclash-android-{arch}-{version}.gz',
    includePrereleases: true,
    mirrorUrl: defaultCoreMirrorUrl,
    useMirror: true,
    dependencies: [],
    capabilities: CoreCapabilities(
      supportedProxyModes: ['tproxy', 'tun'],
      supportedTunStacks: ['mips', 'mixed', 'system'],
      supportsIpv6: true,
      supportsConfigTest: true,
      supportsVersionFlag: true,
      supportsControlApi: true,
    ),
  );

  CoreDescriptor copyWith({
    String? id,
    String? displayName,
    String? executableName,
    bool? bundled,
    String? versionRegex,
    String? updateChannelUrl,
    String? githubReleaseRepo,
    String? releaseAssetTemplate,
    bool? includePrereleases,
    String? mirrorUrl,
    bool? useMirror,
    List<CoreDependency>? dependencies,
    CoreCapabilities? capabilities,
    bool? installed,
    bool? active,
    String? currentVersion,
    Map<String, bool>? installedDependencies,
    CoreVerifiedCapabilities? verifiedCapabilities,
    CoreCompatibilityReport? compatibility,
  }) =>
      CoreDescriptor(
        id: id ?? this.id,
        displayName: displayName ?? this.displayName,
        executableName: executableName ?? this.executableName,
        bundled: bundled ?? this.bundled,
        versionRegex: versionRegex ?? this.versionRegex,
        updateChannelUrl: updateChannelUrl ?? this.updateChannelUrl,
        githubReleaseRepo: githubReleaseRepo ?? this.githubReleaseRepo,
        releaseAssetTemplate: releaseAssetTemplate ?? this.releaseAssetTemplate,
        includePrereleases: includePrereleases ?? this.includePrereleases,
        mirrorUrl: mirrorUrl ?? this.mirrorUrl,
        useMirror: useMirror ?? this.useMirror,
        dependencies: dependencies ?? this.dependencies,
        capabilities: capabilities ?? this.capabilities,
        installed: installed ?? this.installed,
        active: active ?? this.active,
        currentVersion: currentVersion ?? this.currentVersion,
        latestCheckedVersion: latestCheckedVersion,
        installedDependencies:
            installedDependencies ?? this.installedDependencies,
        verifiedCapabilities: verifiedCapabilities ?? this.verifiedCapabilities,
        compatibility: compatibility ?? this.compatibility,
      );

  factory CoreDescriptor.fromMap(Map<Object?, Object?> map) {
    final id = map['id']?.toString().trim() ?? '';
    final displayName = map['displayName']?.toString().trim() ?? '';
    final exec = map['executableName']?.toString().trim() ?? '';
    final bundled = map['bundled'] as bool? ?? false;
    final deps = (map['dependencies'] as Iterable<Object?>?)
            ?.whereType<Map<Object?, Object?>>()
            .map(CoreDependency.fromMap)
            .toList() ??
        const [];
    final installedDepsRaw =
        map['installedDependencies'] as Map<Object?, Object?>?;
    final installedDeps = <String, bool>{
      if (installedDepsRaw != null)
        for (final entry in installedDepsRaw.entries)
          entry.key.toString(): entry.value == true,
    };
    return CoreDescriptor(
      id: id,
      displayName: displayName.isEmpty ? id : displayName,
      executableName: exec.isEmpty ? defaultExecutableName(id) : exec,
      bundled: bundled,
      versionRegex: map['versionRegex']?.toString().trim() ?? '',
      updateChannelUrl: map['updateChannelUrl']?.toString().trim() ?? '',
      githubReleaseRepo: map['githubReleaseRepo']?.toString().trim() ?? '',
      releaseAssetTemplate:
          map['releaseAssetTemplate']?.toString().trim() ?? '',
      includePrereleases: map['includePrereleases'] as bool? ?? false,
      mirrorUrl: map['mirrorUrl']?.toString().trim().isNotEmpty == true
          ? map['mirrorUrl']!.toString().trim()
          : defaultCoreMirrorUrl,
      useMirror: map['useMirror'] as bool? ?? true,
      dependencies: deps,
      capabilities: CoreCapabilities.fromMap(
        map['capabilities'] as Map<Object?, Object?>?,
        conservative: !bundled,
      ),
      installed: map['installed'] as bool? ?? false,
      active: map['active'] as bool? ?? false,
      currentVersion: map['currentVersion']?.toString() ?? '未安装',
      latestCheckedVersion: map['latestCheckedVersion']?.toString(),
      installedDependencies: installedDeps,
      verifiedCapabilities: CoreVerifiedCapabilities.fromMap(
        map['verifiedCapabilities'] as Map<Object?, Object?>?,
      ),
      compatibility: CoreCompatibilityReport.fromMap(
        map['compatibility'] as Map<Object?, Object?>?,
      ),
    );
  }

  Map<String, Object> toMap() => {
        'id': id,
        'displayName': displayName.isEmpty ? id : displayName,
        'executableName':
            executableName.isEmpty ? defaultExecutableName(id) : executableName,
        'bundled': bundled,
        'versionRegex': versionRegex.trim(),
        'updateChannelUrl': updateChannelUrl.trim(),
        'githubReleaseRepo': githubReleaseRepo.trim(),
        'releaseAssetTemplate': releaseAssetTemplate.trim(),
        'includePrereleases': includePrereleases,
        'mirrorUrl': mirrorUrl.trim(),
        'useMirror': useMirror,
        'dependencies': dependencies.map((d) => d.toMap()).toList(),
        'capabilities': capabilities.toMap(),
      };
}
