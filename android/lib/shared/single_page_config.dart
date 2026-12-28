import 'package:flutter/material.dart';

import 'interface_strings.dart';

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
