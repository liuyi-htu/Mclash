import 'dart:async';

import 'package:flutter/material.dart';

import 'interface_strings.dart';

typedef SharedExitRefreshDelegate = Future<void> Function({bool clear});

class SharedExitController extends ChangeNotifier {
  SinglePageExitInfo? _domestic;
  SinglePageExitInfo? _general;
  String? _routeKey;
  bool _refreshing = false;
  bool _cardDelayApplied = false;
  SharedExitRefreshDelegate? _refreshDelegate;
  Completer<void>? _refreshCompleter;

  SinglePageExitInfo? get domestic => _domestic;
  SinglePageExitInfo? get general => _general;
  String? get routeKey => _routeKey;
  bool get refreshing => _refreshing;
  bool get cardDelayApplied => _cardDelayApplied;
  bool get hasExits => _domestic != null || _general != null;

  bool matchesRoute(String routeKey) => hasExits && _routeKey == routeKey;

  bool canDelegateRefresh(String routeKey) =>
      _refreshDelegate != null && routeKey.startsWith('proxy:');

  void attachRefreshDelegate(SharedExitRefreshDelegate delegate) {
    _refreshDelegate = delegate;
  }

  void detachRefreshDelegate(SharedExitRefreshDelegate delegate) {
    if (_refreshDelegate == delegate) {
      _refreshDelegate = null;
    }
  }

  Future<void> waitForRefresh() =>
      _refreshCompleter?.future ?? Future<void>.value();

  Future<bool> refresh({required String routeKey, bool clear = false}) async {
    final delegate = _refreshDelegate;
    if (delegate == null || !routeKey.startsWith('proxy:')) {
      return false;
    }
    await delegate(clear: clear);
    return true;
  }

  void _completeRefresh() {
    final completer = _refreshCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _refreshCompleter = null;
  }

  void setRefreshing(bool value) {
    if (value) {
      if (_refreshCompleter == null || _refreshCompleter!.isCompleted) {
        _refreshCompleter = Completer<void>();
      }
    } else {
      _completeRefresh();
    }
    if (_refreshing == value) return;
    _refreshing = value;
    notifyListeners();
  }

  void update({
    SinglePageExitInfo? domestic,
    SinglePageExitInfo? general,
    required String routeKey,
    bool cardDelayApplied = false,
    bool refreshing = false,
  }) {
    _domestic = domestic;
    _general = general;
    final hasAny = domestic != null || general != null;
    _routeKey = hasAny ? routeKey : null;
    _cardDelayApplied = hasAny && cardDelayApplied;
    _refreshing = refreshing;
    if (refreshing) {
      if (_refreshCompleter == null || _refreshCompleter!.isCompleted) {
        _refreshCompleter = Completer<void>();
      }
    } else {
      _completeRefresh();
    }
    notifyListeners();
  }

  void updateLatencies({int? domesticMs, int? generalMs}) {
    var changed = false;
    if (domesticMs != null &&
        domesticMs > 0 &&
        _domestic != null &&
        _domestic!.latencyMs != domesticMs) {
      _domestic = _domestic!.copyWith(latencyMs: domesticMs);
      changed = true;
    }
    if (generalMs != null &&
        generalMs > 0 &&
        _general != null &&
        _general!.latencyMs != generalMs) {
      _general = _general!.copyWith(latencyMs: generalMs);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void clear() {
    _completeRefresh();
    if (_domestic == null &&
        _general == null &&
        _routeKey == null &&
        !_refreshing &&
        !_cardDelayApplied) {
      return;
    }
    _domestic = null;
    _general = null;
    _routeKey = null;
    _cardDelayApplied = false;
    _refreshing = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _refreshDelegate = null;
    _completeRefresh();
    super.dispose();
  }
}

class SinglePageExitInfo {
  const SinglePageExitInfo({
    required this.latencyMs,
    required this.flag,
    required this.locationZh,
    required this.locationEn,
    required this.ip,
    this.latencyColor,
  });

  final int latencyMs;
  final String flag;
  final String locationZh;
  final String locationEn;
  final String ip;
  final Color? latencyColor;

  SinglePageExitInfo copyWith({int? latencyMs, Color? latencyColor}) =>
      SinglePageExitInfo(
        latencyMs: latencyMs ?? this.latencyMs,
        flag: flag,
        locationZh: locationZh,
        locationEn: locationEn,
        ip: ip,
        latencyColor: latencyColor ?? this.latencyColor,
      );

  String localizedLocation(BuildContext context) =>
      context.tr(context.usesEnglish ? locationEn : locationZh);
}

class SinglePageCategory {
  const SinglePageCategory({
    required this.index,
    required this.label,
    required this.nodes,
    this.usage,
    this.subscriptionUrl,
    this.website,
    this.onEdit,
    this.onUpdate,
    this.onDelete,
    this.subscription = false,
  });

  final int index;
  final String label;
  final List<String> nodes;
  final bool subscription;
  final String? usage;
  final String? subscriptionUrl;
  final Uri? website;
  final VoidCallback? onEdit;
  final VoidCallback? onUpdate;
  final VoidCallback? onDelete;

  SinglePageCategory copyWith({List<String>? nodes}) => SinglePageCategory(
        index: index,
        label: label,
        nodes: nodes ?? this.nodes,
        subscription: subscription,
        usage: usage,
        subscriptionUrl: subscriptionUrl,
        website: website,
        onEdit: onEdit,
        onUpdate: onUpdate,
        onDelete: onDelete,
      );
}

enum SinglePageNodeAction { edit, share, delete }

class SinglePageConfig {
  const SinglePageConfig({
    required this.profileId,
    required this.categories,
    required this.addButton,
    required this.management,
    required this.onRefresh,
    this.nodeDetails = const {},
    this.delays = const {},
    this.groupMembers = const {},
    this.groupTypes = const {},
    this.sourceCount,
    this.profilePicker,
    this.onNodeAction,
    this.loading = false,
  });

  final String? profileId;
  final List<SinglePageCategory> categories;
  final Widget addButton;
  final Widget? profilePicker;
  final List<Widget> management;
  final Map<String, Map<String, dynamic>> nodeDetails;
  final Map<String, int> delays;
  final Map<String, Set<String>> groupMembers;
  final Map<String, String> groupTypes;
  final int? sourceCount;
  final bool loading;

  int get effectiveSourceCount =>
      sourceCount ?? (categories.length > 1 ? categories.length - 1 : 0);
  final Future<void> Function() onRefresh;
  final void Function(String, SinglePageNodeAction)? onNodeAction;

  SinglePageConfig copyWith({List<SinglePageCategory>? categories}) =>
      SinglePageConfig(
        profileId: profileId,
        categories: categories ?? this.categories,
        addButton: addButton,
        profilePicker: profilePicker,
        management: management,
        nodeDetails: nodeDetails,
        delays: delays,
        groupMembers: groupMembers,
        groupTypes: groupTypes,
        sourceCount: sourceCount,
        loading: loading,
        onRefresh: onRefresh,
        onNodeAction: onNodeAction,
      );
}
