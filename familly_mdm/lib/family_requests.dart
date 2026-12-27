import 'dart:convert';

import 'package:crypto/crypto.dart';

typedef _Request = Map<Object?, Object?>;
typedef _Application = ({String source, String name});

final _channel = RegExp(r'^[0-9a-f]{32}$');
final _requestId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);
final _package = RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$');
final _appStoreId = RegExp(r'^[1-9][0-9]{0,17}$');
_Application? _application(_Request row, String? platform) {
  final source = row['source'];
  if (row.containsKey('apkOrigin')) return null;
  final managed = row['delivery'] == 'managed-play';
  if (row.containsKey('delivery') && (!managed || source != 'play')) {
    return null;
  }
  final id = row['id'];
  final name = row['packageName'];
  final digest = row['sha256'];
  final signer = row['signerSha256'];
  final version = row['version'];
  final size = row['size'];
  if (row['status'] != 'pending' ||
      id is! String ||
      !_requestId.hasMatch(id) ||
      source is! String ||
      name is! String ||
      digest is! String ||
      signer is! String ||
      version is! String ||
      size is! int) {
    return null;
  }
  if (source == 'appstore') {
    if (platform != 'ios' || !_appStoreId.hasMatch(name)) return null;
  } else if (platform != 'android' ||
      source != 'play' ||
      name.length > 255 ||
      name == 'org.familly.mdm' ||
      !_package.hasMatch(name)) {
    return null;
  }
  if (signer.isNotEmpty ||
      version.isNotEmpty ||
      size != 0 ||
      digest != sha256.convert(utf8.encode('$source:$name')).toString()) {
    return null;
  }
  return (source: source, name: name);
}

/// Keep first appearance order, including unmatched requests, and never decide
/// two requests from the same device with one action.
List<List<Map<Object?, Object?>>> groupRequests(
  List<Map<Object?, Object?>> pending,
  Map<String, String> groupByChannel,
  Map<String, String> platformByChannel,
) {
  final result = <List<_Request>>[];
  final occurrences = <(String, _Application), int>{};
  final groups = <(String, _Application, int), List<_Request>>{};
  for (final row in pending) {
    final channel = row['channel'];
    final child = groupByChannel[channel];
    if (channel is! String ||
        !_channel.hasMatch(channel) ||
        child == null ||
        child.trim().isEmpty) {
      result.add([row]);
      continue;
    }
    final app = _application(row, platformByChannel[channel]);
    if (app == null) {
      result.add([row]);
      continue;
    }
    final deviceKey = (channel, app);
    final index = occurrences[deviceKey] ?? 0;
    occurrences[deviceKey] = index + 1;
    final batch = groups.putIfAbsent((child, app, index), () {
      final items = <_Request>[];
      result.add(items);
      return items;
    });
    batch.add(row);
  }
  return result;
}

/// Devices with their own requests keep their own IDs. Only a verified store
/// listing can give another device an approval without a local request.
List<String> additionalApprovalChannels(
  List<Map<Object?, Object?>> batch,
  Map<String, String> groupByChannel,
  Map<String, String> platformByChannel,
) {
  if (batch.isEmpty) return [];
  final channel = batch.first['channel'];
  final group = groupByChannel[channel];
  final platform = platformByChannel[channel];
  if (channel is! String ||
      !_channel.hasMatch(channel) ||
      group == null ||
      group.trim().isEmpty) {
    return [];
  }
  final app = _application(batch.first, platform);
  if (app == null) return [];
  final requested = batch.map((row) => row['channel']).toSet();
  return [
    for (final entry in groupByChannel.entries)
      if (entry.value == group &&
          _channel.hasMatch(entry.key) &&
          platformByChannel[entry.key] == platform &&
          !requested.contains(entry.key))
        entry.key,
  ];
}
