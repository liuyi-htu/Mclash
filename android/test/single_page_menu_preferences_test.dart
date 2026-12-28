import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/config_menu_settings.dart';

void main() {
  test('SinglePageMenuPreferences persists all three switches across reloads',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('mclash-single-page-menu-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/single-page-menu.json');

    final writer = SinglePageMenuPreferences(fileProvider: () async => file);
    await writer.load();
    expect(writer.current.filteredOnly, isFalse);
    expect(writer.current.sortByDelay, isFalse);
    expect(writer.current.showIp, isFalse);

    await writer.update(filteredOnly: true);
    await writer.update(sortByDelay: true);
    await writer.update(showIp: true);

    final reader = SinglePageMenuPreferences(fileProvider: () async => file);
    final loaded = await reader.load();
    expect(loaded.filteredOnly, isTrue);
    expect(loaded.sortByDelay, isTrue);
    expect(loaded.showIp, isTrue);

    await reader.update(sortByDelay: false);
    final secondReader =
        SinglePageMenuPreferences(fileProvider: () async => file);
    final reloaded = await secondReader.load();
    expect(reloaded.filteredOnly, isTrue);
    expect(reloaded.sortByDelay, isFalse);
    expect(reloaded.showIp, isTrue);
  });

  test('SinglePageMenuPreferences handles corrupted json with defaults',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('mclash-single-page-menu-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/single-page-menu.json');
    await file.writeAsString('["not-a-map"]');

    final prefs = SinglePageMenuPreferences(fileProvider: () async => file);
    final loaded = await prefs.load();
    expect(loaded.filteredOnly, isFalse);
    expect(loaded.sortByDelay, isFalse);
    expect(loaded.showIp, isFalse);
  });

  test('in-flight load does not overwrite a newer toggle update', () async {
    final directory =
        await Directory.systemTemp.createTemp('mclash-single-page-menu-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/single-page-menu.json');
    await file.writeAsString(
      '{"filteredOnly":true,"sortByDelay":true,"showIp":false}',
    );

    final gate = Completer<File?>();
    var calls = 0;
    final prefs = SinglePageMenuPreferences(fileProvider: () {
      calls++;
      return calls == 1 ? gate.future : Future.value(file);
    });

    final loadFuture = prefs.load();
    final updateFuture = prefs.update(showIp: true);
    final second = prefs.update(showIp: false);
    final last = prefs.update(showIp: true);
    expect(prefs.current.showIp, isTrue);
    gate.complete(file);
    final loaded = await loadFuture;
    await Future.wait([updateFuture, second, last]);
    final fresh =
        await SinglePageMenuPreferences(fileProvider: () async => file).load();
    expect(fresh.filteredOnly && fresh.sortByDelay && fresh.showIp, isTrue);

    expect(loaded.showIp, isTrue);
    expect(prefs.current.showIp, isTrue);
  });

  test('listeners are notified immediately when shared preferences change',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('mclash-single-page-menu-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/single-page-menu.json');

    final prefs = SinglePageMenuPreferences(fileProvider: () async => file);
    var notifications = 0;
    prefs.addListener(() => notifications++);

    final write = prefs.update(showIp: true);
    expect(prefs.current.showIp, isTrue);
    expect(notifications, 1);
    await write;
  });

  test('failed reads do not overwrite the file and writes recover', () async {
    final dir = await Directory.systemTemp.createTemp('menu-retry');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/prefs.json');
    await file.writeAsString('{"sortByDelay":true}');
    var available = false;
    final prefs = SinglePageMenuPreferences(
        fileProvider: () async => available ? file : null);
    await expectLater(
        prefs.update(showIp: true), throwsA(isA<FileSystemException>()));
    expect(await file.readAsString(), '{"sortByDelay":true}');
    available = true;
    await prefs.load();
    expect(prefs.current.sortByDelay && prefs.current.showIp, isTrue);
    available = false;
    await expectLater(
        prefs.update(filteredOnly: true), throwsA(isA<FileSystemException>()));
    available = true;
    await prefs.update(showIp: false);
    final saved =
        await SinglePageMenuPreferences(fileProvider: () async => file).load();
    expect(saved.filteredOnly && saved.sortByDelay && !saved.showIp, isTrue);
  });

  test('dispose during initial read still flushes accepted edits', () async {
    final dir = await Directory.systemTemp.createTemp('menu-dispose');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/prefs.json');
    await file.writeAsString('{"showIp":true}');
    final gate = Completer<File?>();
    final prefs = SinglePageMenuPreferences(fileProvider: () => gate.future);
    final load = prefs.load();
    final write = prefs.update(sortByDelay: true);
    prefs.dispose();
    gate.complete(file);
    await load;
    await write;
    final saved =
        await SinglePageMenuPreferences(fileProvider: () async => file).load();
    expect(saved.sortByDelay && saved.showIp, isTrue);
  });
}
