import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:familly_mdm/family_requests.dart';
import 'package:flutter_test/flutter_test.dart';

const _a = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _b = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _c = 'cccccccccccccccccccccccccccccccc';
const _d = 'dddddddddddddddddddddddddddddddd';
const _groups = {_a: 'one', _b: 'one', _c: 'two', _d: 'two'};
const _android = {_a: 'android', _b: 'android', _c: 'android', _d: 'android'};
const _ios = {_a: 'ios', _b: 'ios', _c: 'ios', _d: 'ios'};

Map<Object?, Object?> _request(
  String channel, {
  String source = 'play',
  String package = 'com.example.Game_2',
  int index = 0,
}) => {
  'channel': channel,
  'id': 'ce188a49-5a8b-43ea-b98b-e514a731d4$index${channel[0]}',
  'status': 'pending',
  'label': 'Dessin',
  'createdAt': 1798131600000,
  if (source != 'apk') 'source': source,
  'packageName': package,
  'sha256': sha256.convert(utf8.encode('$source:$package')).toString(),
  'version': source == 'apk' ? '1.0' : '',
  'size': source == 'apk' ? 123456 : 0,
  'signerSha256': source == 'apk' ? 'a' * 64 : '',
};

void main() {
  test('Aptoide reste lié au fichier et aux Android du même enfant', () {
    final first = _request(_a, source: 'apk')..['apkOrigin'] = 'aptoide';
    final file = _request(_b, source: 'apk');
    expect(additionalApprovalChannels([first], _groups, _android), [_b]);
    expect(
      additionalApprovalChannels([first], _groups, {..._android, _b: 'ios'}),
      isEmpty,
    );
    expect(archiveRequest(first, matching: file), isFalse);
    file['apkOrigin'] = 'aptoide';
    expect(archiveRequest(first, matching: file), isTrue);
    file['sha256'] = '0' * 64;
    expect(archiveRequest(first, matching: file), isFalse);
  });

  test(
    'extends a single verified listing only within one group and one platform',
    () {
      final first = _request(_a);
      expect(additionalApprovalChannels([first], _groups, _android), [_b]);
      expect(
        additionalApprovalChannels([first, _request(_b)], _groups, _android),
        isEmpty,
      );
      expect(additionalApprovalChannels([first], {}, _android), isEmpty);
      expect(
        additionalApprovalChannels([first], _groups, {..._android, _b: 'ios'}),
        isEmpty,
      );
      expect(
        additionalApprovalChannels(
          [_request(_a, source: 'appstore', package: '123')],
          _groups,
          _ios,
        ),
        [_b],
      );
      for (final row in [
        _request(_a, source: 'apk'),
        _request(_a, package: ''),
        {...first, 'sha256': 'e' * 64},
        {...first, 'status': 'denied'},
        {...first, 'delivery': 'unknown'},
      ]) {
        expect(additionalApprovalChannels([row], _groups, _android), isEmpty);
      }
      final managed = _request(_b)..['delivery'] = 'managed-play';
      expect(groupRequests([first, managed], _groups, _android), [
        [first, managed],
      ]);
    },
  );

  test('preserves order and separates repeated requests on each device', () {
    final first = _request(_a);
    final otherChild = _request(_c);
    final next = _request(_a, index: 1);
    final otherApp = _request(_b, package: 'com.example.Other');
    final peer = _request(_b, index: 1);
    final peerNext = _request(_b, index: 2);
    final rows = [first, otherChild, next, otherApp, peer, peerNext];
    final batches = groupRequests(rows, _groups, _android);
    expect(batches, [
      [first, peer],
      [otherChild],
      [next, peerNext],
      [otherApp],
    ]);
    expect(batches.first.first, same(first));
    expect(rows, [first, otherChild, next, otherApp, peer, peerNext]);
    expect(groupRequests([], _groups, _android), isEmpty);
  });

  test(
    'unknown groups and missing or inconsistent platforms stay individual',
    () {
      final rows = [_request(_a), _request(_b)];
      for (final groups in [
        <String, String>{},
        {_a: ' ', _b: ' '},
        {_a: 'one'},
      ]) {
        expect(groupRequests(rows, groups, _android), hasLength(2));
      }
      for (final platforms in [
        _ios,
        {_a: 'android'},
        {_a: 'android', _b: 'ios'},
      ]) {
        expect(groupRequests(rows, _groups, platforms), hasLength(2));
      }
    },
  );

  test('matches App Store numeric IDs only for the same child on iOS', () {
    for (final id in [
      '1',
      '123456789012345678',
      '',
      '01',
      '-1',
      '1a',
      '1234567890123456789',
      'com.example.Game',
    ]) {
      final rows = [
        for (final channel in [_a, _c, _b, _d])
          _request(channel, source: 'appstore', package: id),
      ];
      final valid = id == '1' || id == '123456789012345678';
      expect(groupRequests(rows, _groups, _ios), hasLength(valid ? 2 : 4));
      expect(groupRequests(rows, _groups, _android), hasLength(4));
    }
  });

  test(
    'Play rejects unknown or malformed packages even with matching labels',
    () {
      for (final name in [
        '',
        'org.familly.mdm',
        'com.2game',
        'game',
        'com.game ',
        'com.a-b',
        'com.${'x' * 252}',
      ]) {
        final rows = [_request(_a, package: name), _request(_b, package: name)];
        expect(groupRequests(rows, _groups, _android), hasLength(2));
      }
      for (final key in [
        'source',
        'id',
        'packageName',
        'sha256',
        'version',
        'size',
        'signerSha256',
        'channel',
        'status',
      ]) {
        final rows = [_request(_a)..remove(key), _request(_b)..remove(key)];
        expect(
          groupRequests(rows, _groups, _android),
          hasLength(2),
          reason: key,
        );
      }
      for (final invalid in [
        {'source': 'other'},
        {'sha256': 'a' * 64},
        {'status': 'approved'},
        {'id': '1'},
        {'size': 1},
        {'signerSha256': null},
      ]) {
        final rows = [
          _request(_a)..addAll(invalid),
          _request(_b)..addAll(invalid),
        ];
        expect(groupRequests(rows, _groups, _android), hasLength(2));
      }
    },
  );

  test(
    'APK requires the identical file, signer and version, independent of Play',
    () {
      final file = _request(_a, source: 'apk');
      final peer = _request(_b, source: 'apk')..['source'] = 'apk';
      final store = _request(_b, index: 1);
      expect(groupRequests([file, store, peer], _groups, _android), [
        [file, peer],
        [store],
      ]);
      expect(groupRequests([file, peer], _groups, _ios), hasLength(2));
      for (final different in [
        {'sha256': 'e' * 64},
        {'signerSha256': 'b' * 64},
        {'version': '2.0'},
        {'size': 1234},
      ]) {
        expect(
          groupRequests(
            [
              file,
              {...peer, ...different},
            ],
            _groups,
            _android,
          ),
          hasLength(2),
        );
      }
      for (final invalid in [
        {'sha256': 'g' * 64},
        {'signerSha256': 'a' * 63},
        {'version': ' '},
        {'version': '1\n2'},
        {'version': null},
        {'size': 0},
      ]) {
        final rows = [
          {...file, ...invalid},
          {...peer, ...invalid},
        ];
        expect(groupRequests(rows, _groups, _android), hasLength(2));
      }
    },
  );
}
