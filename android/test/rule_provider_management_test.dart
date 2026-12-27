import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/config_rule.dart';
import 'package:mclash/shared/rule_provider_management.dart';
import 'package:mclash/shared/config_management.dart';
import 'package:yaml/yaml.dart';

const source = '''
# keep this comment
proxies: []
proxy-groups: []
rule-providers:
  old:
    type: http
    url: https://example.org/rules.yaml
    behavior: domain
    header: {User-Agent: [custom]}
rules: ['RULE-SET,old,DIRECT', 'DOMAIN,old,DIRECT', 'AND,((RULE-SET,old),(NETWORK,TCP)),DIRECT']
sub-rules: {child: ['RULE-SET,old,REJECT']}
''';
void main() {
  test('provider rename updates direct, nested and sub-rule references', () {
    final provider = configRuleProviders(source)['old']!;
    final next =
        updateConfigRuleProvider(source, 'new', provider, oldName: 'old');
    final config = loadYaml(next) as Map;
    expect(configRuleProviders(next).keys, ['new']);
    expect(configRuleProviders(next)['new']!['header'], provider['header']);
    expect(config['rules'], [
      'RULE-SET,new,DIRECT',
      'DOMAIN,old,DIRECT',
      'AND,((RULE-SET,new),(NETWORK,TCP)),DIRECT'
    ]);
    expect(config['sub-rules']['child'], ['RULE-SET,new,REJECT']);
    expect(next, contains('# keep this comment'));
    expect(
        deleteOrphanedRuleProvidersForRule(next, 'RULE-SET,new,DIRECT'), next);
  });
  test(
      'add and delete preserve other configuration and reject invalid providers',
      () {
    const empty = 'rules: [MATCH,DIRECT]\n';
    const provider = {
      'type': 'inline',
      'behavior': 'classical',
      'payload': ['DOMAIN,example.org']
    };
    final next = updateConfigRuleProvider(empty, 'local', provider);
    expect(configRuleProviders(next)['local']!['payload'], provider['payload']);
    expect(
        configRuleProviders(
            deleteOrphanedRuleProvidersForRule(next, 'RULE-SET,local,DIRECT')),
        isEmpty);
    for (final invalid in [
      {...provider, 'payload': <String>[]},
      {...provider, 'format': 'mrs'},
      {'type': 'http', 'behavior': 'domain', 'url': 'invalid'},
      {'type': 'file', 'behavior': 'domain'},
    ]) {
      expect(() => updateConfigRuleProvider(empty, 'bad', invalid),
          throwsFormatException);
    }
    expect(() => updateConfigRuleProvider(next, 'local', provider),
        throwsFormatException);
    expect(loadYaml(next)['rules'], loadYaml(empty)['rules']);
  });
  test('config action order omits standalone ruleProviders entry', () {
    for (final content in [
      '',
      source,
      'rules: []\nrule-providers: {}\nproxies: []\n'
    ]) {
      final actions = configActionOrder(content);
      expect(actions, isNot(contains('ruleProviders')));
      expect(actions, contains('rules'));
    }
  });
  test('auto path, bidirectional toggle linkage, and orphan cleanup', () {
    const yaml = '''
dns:
  nameserver-policy:
    "rule-set:shared-dns": ["https://dns.alidns.com/dns-query"]
rule-providers:
  only-one:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/one.mrs
  shared-dns:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/dns.mrs
  shared-two:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/two.mrs
rules:
  - RULE-SET,only-one,DIRECT
  - RULE-SET,shared-dns,DIRECT
  - RULE-SET,shared-two,DIRECT
  - RULE-SET,shared-two,REJECT
  - MATCH,DIRECT
''';
    final added = updateConfigRuleProvider(yaml, 'auto-mrs', {
      'type': 'http',
      'behavior': 'domain',
      'format': 'mrs',
      'url': 'https://v6.gh-proxy.org/https://example.org/auto.mrs',
      'interval': 86400,
    });
    expect(configRuleProviders(added)['auto-mrs']!['path'],
        './ruleset/auto-mrs.mrs');

    expect(countRuleProviderReferences(yaml, 'shared-dns').dns, 1);
    expect(countRuleProviderReferences(yaml, 'shared-two').rules, 2);

    // Disabling only-one rule disables its provider.
    final disabledOne = disableUnusedRuleProvidersForRule(
      yaml.replaceFirst('- RULE-SET,only-one,DIRECT',
          '- mclash-disabled: RULE-SET,only-one,DIRECT'),
      'RULE-SET,only-one,DIRECT',
    );
    expect(
        isConfigRuleProviderEnabled(
            configRuleProviders(disabledOne)['only-one']!),
        isFalse);

    // Disabling rule referencing shared-dns keeps provider enabled (DNS still uses it).
    final disabledDnsRule = disableUnusedRuleProvidersForRule(
      yaml.replaceFirst('- RULE-SET,shared-dns,DIRECT',
          '- mclash-disabled: RULE-SET,shared-dns,DIRECT'),
      'RULE-SET,shared-dns,DIRECT',
    );
    expect(
        isConfigRuleProviderEnabled(
            configRuleProviders(disabledDnsRule)['shared-dns']!),
        isTrue);

    // Deleting last reference removes orphan; deleting one of two keeps provider.
    final deletedOrphan = deleteOrphanedRuleProvidersForRule(
      yaml.replaceFirst('  - RULE-SET,only-one,DIRECT\n', ''),
      'RULE-SET,only-one,DIRECT',
    );
    expect(configRuleProviders(deletedOrphan).containsKey('only-one'), isFalse);

    final deletedShared = deleteOrphanedRuleProvidersForRule(
      yaml.replaceFirst('  - RULE-SET,shared-two,REJECT\n', ''),
      'RULE-SET,shared-two,REJECT',
    );
    expect(
        configRuleProviders(deletedShared).containsKey('shared-two'), isTrue);
  });
  test('editing disabled rule to create new provider keeps it disabled', () {
    const yaml = '''
rule-providers:
  existing-off:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/off.mrs
    mclash-disabled: true
rules:
  - mclash-disabled: RULE-SET,existing-off,REJECT
  - MATCH,DIRECT
''';
    final next = applyRuleEditWithProvider(
      yaml,
      nextRules: const [],
      saveRules: (c, __) => c.replaceFirst(
          'RULE-SET,existing-off,REJECT', 'RULE-SET,new-disabled,REJECT'),
      oldRuleText: 'RULE-SET,existing-off,REJECT',
      newRuleText: 'RULE-SET,new-disabled,REJECT',
      ruleEnabled: false,
      providerName: 'new-disabled',
      providerOldName: null,
      provider: const {
        'type': 'http',
        'behavior': 'domain',
        'format': 'mrs',
        'url': 'https://example.org/new-disabled.mrs',
        'interval': 86400,
      },
    );
    final providers = configRuleProviders(next);
    expect(providers.containsKey('existing-off'), isFalse);
    expect(providers.containsKey('new-disabled'), isTrue);
    expect(isConfigRuleProviderEnabled(providers['new-disabled']!), isFalse);
  });
  test('toggle protection, DNS rename sync, rule linkage and runtime filter',
      () {
    const yaml = '''
dns:
  nameserver-policy:
    "rule-set:cn": ["https://dns.alidns.com/dns-query"]
rule-providers:
  active:
    type: http
    behavior: domain
    url: https://example.org/active.mrs
    format: mrs
  cn:
    type: http
    behavior: domain
    url: https://example.org/cn.mrs
    format: mrs
  only-disabled-ref:
    type: http
    behavior: domain
    url: https://example.org/off.mrs
    format: mrs
  turned-off:
    type: http
    behavior: domain
    url: https://example.org/turned-off.mrs
    format: mrs
    mclash-disabled: true
rules:
  - RULE-SET,active,DIRECT
  - mclash-disabled: RULE-SET,only-disabled-ref,REJECT
  - MATCH,DIRECT
''';
    expect(disableUnusedRuleProvidersForRule(yaml, 'RULE-SET,active,DIRECT'),
        yaml);
    expect(disableUnusedRuleProvidersForRule(yaml, 'RULE-SET,cn,DIRECT'), yaml);
    final disabled = disableUnusedRuleProvidersForRule(
        yaml, 'RULE-SET,only-disabled-ref,REJECT');
    expect(
        isConfigRuleProviderEnabled(
            configRuleProviders(disabled)['only-disabled-ref']!),
        isFalse);

    final renamedCn = updateConfigRuleProvider(
      disabled,
      'cn-renamed',
      configRuleProviders(disabled)['cn']!,
      oldName: 'cn',
    );
    expect(
        (loadYaml(renamedCn)['dns']['nameserver-policy'] as Map)
            .containsKey('rule-set:cn-renamed'),
        isTrue);

    final preserved = updateConfigRuleProvider(
      renamedCn,
      'off-renamed',
      {
        'type': 'http',
        'behavior': 'domain',
        'format': 'mrs',
        'url': 'https://example.org/off2.mrs',
      },
      oldName: 'only-disabled-ref',
    );
    expect(
        isConfigRuleProviderEnabled(
            configRuleProviders(preserved)['off-renamed']!),
        isFalse);

    final linked = enableRuleProvidersForRule(
      preserved,
      'AND,((NETWORK,UDP),(DST-PORT,443),(NOT,((RULE-SET,turned-off)))),REJECT',
    );
    expect(
        isConfigRuleProviderEnabled(configRuleProviders(linked)['turned-off']!),
        isTrue);

    final runtime = runtimeConfigRuleProviders(
        (loadYaml(preserved) as Map)['rule-providers'])!;
    expect(runtime.containsKey('off-renamed'), isFalse);
    expect(runtime.containsKey('turned-off'), isFalse);
    expect(runtime.containsKey('active'), isTrue);
    expect(
        runtime.values.every((v) => !(v as Map).containsKey('mclash-disabled')),
        isTrue);
  });

  test(
      'deleting last enabled RULE-SET disables provider still referenced by disabled rule, supports spaces and default path conflict checks',
      () {
    const content = '''
rule-providers:
  my list:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/my.mrs
    path: ./ruleset/existing.mrs
rules:
  - RULE-SET,my list,DIRECT
  - mclash-disabled: RULE-SET,my list,REJECT
  - MATCH,DIRECT
''';
    expect(
        referencedRuleProvidersInRule('RULE-SET,my list,DIRECT'), ['my list']);
    expect(
        referencedRuleProvidersInDnsKey('rule-set:my list,rule-set:other set'),
        ['my list', 'other set']);

    final afterDelete = applyRuleEditWithProvider(
      content,
      nextRules: const [
        ConfigRule('RULE-SET,my list,REJECT', enabled: false),
        ConfigRule('MATCH,DIRECT'),
      ],
      saveRules: updateConfigRules,
      oldRuleText: 'RULE-SET,my list,DIRECT',
      newRuleText: null,
      ruleEnabled: false,
    );
    expect(configRuleProviders(afterDelete).containsKey('my list'), isTrue);
    expect(
      isConfigRuleProviderEnabled(configRuleProviders(afterDelete)['my list']!),
      isFalse,
    );

    final kept = runtimeConfigRuleProviders(
      (loadYaml(afterDelete) as Map)['rule-providers'],
      requiredNames: {'my list'},
    )!;
    expect(kept.containsKey('my list'), isTrue);
    expect((kept['my list'] as Map).containsKey('mclash-disabled'), isFalse);

    expect(
      () => updateConfigRuleProvider(content, 'existing', {
        'type': 'http',
        'behavior': 'domain',
        'format': 'mrs',
        'url': 'https://example.org/new.mrs',
      }),
      throwsFormatException,
    );
  });
}
