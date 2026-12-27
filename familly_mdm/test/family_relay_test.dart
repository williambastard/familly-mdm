import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as crypto;
import 'package:familly_mdm/child_profiles.dart';
import 'package:familly_mdm/family.dart';
import 'package:flutter_test/flutter_test.dart';

const _phone = {
  'channel': 'be45cb2605bf36bebde684841a28f0fd',
  'code': '0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45',
  'platform': 'android',
};
const _tablet = {
  'channel': 'fc2e2c73072bfa2bda03ff9307472deb',
  'code': '1011-1213-1415-1617-1819-1a1b-1c1d-1e1f-fc2e',
  'platform': 'ios',
};

Future<int> _startRelay() async {
  final directory = await Directory.systemTemp.createTemp('family-test-');
  addTearDown(() => directory.delete(recursive: true));
  final process = await Process.start('python3', [
    '-B',
    '-c',
    '''
import sys
from server import Relay

with Relay(("127.0.0.1", 0), database=sys.argv[1]) as relay:
    print(relay.server_port, flush=True)
    relay.serve_forever()
''',
    '${directory.path}/relay.sqlite3',
  ], workingDirectory: 'relay');
  final errors = process.stderr.transform(utf8.decoder).join();
  addTearDown(() async {
    process.kill();
    await process.exitCode;
    expect(await errors, isEmpty);
  });
  final port = await process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first
      .timeout(const Duration(seconds: 5));
  return int.parse(port);
}

void _expectNoParentAccess(FamilyAccount account) {
  expect(account.roster, isNull);
  expect(account.pending, isEmpty);
  expect(jsonDecode(account.save()), isNot(contains('master')));
}

Future<FamilyJson> _reserve(HttpClient client, Uri route, String auth) async {
  final request = await client.putUrl(route.resolve('time'));
  request.headers
    ..set(HttpHeaders.authorizationHeader, auth)
    ..contentType = ContentType.json;
  final bytes = utf8.encode(
    jsonEncode({'active': true, 'lease': '', 'unused': 0}),
  );
  request.contentLength = bytes.length;
  request.add(bytes);
  final response = await request.close();
  expect(response.statusCode, 200);
  return jsonDecode(await response.transform(utf8.decoder).join());
}

void main() {
  test('Une punition suit un seul profil sur deux Android', () async {
    final port = await _startRelay();
    final api = FamilyApi(
      'https://relay.example',
      FamilyApi.generateCode(),
      transport: (uri, auth, body) => familyHttp(
        uri.replace(scheme: 'http', host: '127.0.0.1', port: port),
        auth,
        body,
      ),
    );
    var parent = await api.create('Parent', [
      {..._phone, 'name': 'Téléphone'},
      {..._tablet, 'platform': 'android', 'name': 'Tablette'},
    ]);
    late String lea, zoe;
    parent = await api.edit(parent, (r) {
      lea = r.editProfile(null, 'Léa', {
        _phone['channel']!,
        _tablet['channel']!,
      }, verifier: base64.encode(List.filled(32, 1)));
      zoe = r.editProfile(null, 'Zoé', {
        _tablet['channel']!,
      }, verifier: base64.encode(List.filled(32, 2)));
    });
    final before = await api.watchTime(parent);
    await api.setPunishment(parent, lea, minutes: 15);
    final live = await api.watchTime(parent, before.revision);
    final session = live.budgets[lea]!['punishment'];
    expect(session['total'], 15);
    expect(live.budgets[zoe], before.budgets[zoe]);
    expect((await api.refresh(parent)).budgets[lea]!['punishment'], session);
    expect(parent.save(), isNot(contains(session['id'])));
    await expectLater(
      api.setPunishment(parent, lea, minutes: 300),
      throwsA(isA<FamilyError>().having((e) => e.status, 'HTTP', 409)),
    );
    await api.setPunishment(parent, lea, stopSession: session['id']);
    final after = await api.watchTime(parent, live.revision);
    expect(after.budgets, before.budgets);
  });

  test(
    'Chaque Android ne reçoit que les profils qui lui sont associés',
    () async {
      final port = await _startRelay();
      final api = FamilyApi(
        'https://relay.example',
        FamilyApi.generateCode(),
        transport: (uri, auth, body) => familyHttp(
          uri.replace(scheme: 'http', host: '127.0.0.1', port: port),
          auth,
          body,
        ),
      );
      final route = Uri.parse('http://127.0.0.1:$port/v1/families/apps');
      final phone = _phone['channel']!;
      final tablet = _tablet['channel']!;
      final leaCode = base64.encode(List.filled(32, 1));
      final zoeCode = base64.encode(List.filled(32, 2));
      var parent = await api.create('Parent', [
        {..._phone, 'name': 'Téléphone'},
        {..._tablet, 'platform': 'android', 'name': 'Tablette'},
      ]);

      // Read the same encrypted grants as each Android, using only its test
      // pairing. An unrelated profile must not even appear in this directory.
      Future<FamilyJson> read(int start, [String? id]) async {
        final hmac = Hmac(sha256, List.generate(16, (i) => i + start));
        Digest derive(String use) => hmac.convert(
          utf8.encode('familly/apps/v1/$use${id == null ? '' : '/$id'}'),
        );
        final auth = derive('auth');
        final member = sha256.convert(auth.bytes);
        final result = await familyHttp(route, 'FamillyApps $auth', null);
        final grant = result['grant'] as String;
        final bytes = base64Url.decode(base64Url.normalize(grant));
        final data = await crypto.AesGcm.with256bits().decrypt(
          crypto.SecretBox.fromConcatenation(
            bytes,
            nonceLength: 12,
            macLength: 16,
          ),
          secretKey: crypto.SecretKey(derive('grant').bytes),
          aad: utf8.encode('familly/apps/v1/$member'),
        );
        return jsonDecode(utf8.decode(data)) as FamilyJson;
      }

      late String lea, zoe;
      parent = await api.edit(parent, (r) {
        lea = r.editProfile(null, 'Léa', {phone, tablet}, verifier: leaCode);
        zoe = r.editProfile(null, 'Zoé', {tablet}, verifier: zoeCode);
        r.allowed[lea] = {'org.example.draw'};
      });
      final first = (await read(0))['directory'];
      final shared = (await read(16))['directory'];
      final reported = {
        'channel': phone,
        'settings': {
          'profiles': {'revision': first['revision'], 'familyManaged': true},
        },
      };
      expect(
        profileStatus(parent.roster, reported),
        'Léa · Synchronisation confirmée',
      );
      expect(first['children'].single['planned'], 1);
      expect(first['children'], hasLength(1));
      expect(first['children'].single['id'], lea);
      expect(first['children'].single['allowed'], ['org.example.draw']);
      expect(jsonEncode(first), isNot(contains(zoeCode)));
      expect(
        (shared['children'] as List).map((c) => c['id']),
        unorderedEquals([lea, zoe]),
      );
      expect((await read(0, lea))['key'], (await read(16, lea))['key']);
      final missing = throwsA(
        isA<FamilyError>().having((e) => e.status, 'HTTP', 404),
      );
      await expectLater(read(0, zoe), missing);

      // On the shared tablet a second code must spend from a different
      // account. The tablet's directory itself cannot spend any time.
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<FamilyJson> reserve(int device, [String? id]) {
        final hmac = Hmac(sha256, List.generate(16, (i) => i + device));
        final suffix = id == null ? '' : '/$id';
        final key = hmac.convert(utf8.encode('familly/apps/v1/auth$suffix'));
        return _reserve(client, route, 'FamillyApps $key');
      }

      expect((await reserve(16)).containsKey('credit'), isFalse);
      final a = await reserve(0, lea);
      final b = await reserve(16, lea);
      final c = await reserve(16, zoe);
      expect([a['id'], b['id'], c['id']], [lea, lea, zoe]);
      expect(c['remaining'], 30 * 60000);
      if (a['renewAt'] == b['renewAt']) {
        expect(b['remaining'], a['remaining'] - a['credit']);
      }
      expect((await reserve(0, zoe))['assigned'], 0);

      parent = await api.edit(FamilyAccount.read(parent.save()), (r) {
        r.editProfile(lea, 'Lili', {phone, tablet});
        r.allowed[lea] = {'org.example.game'};
      });
      expect(profileStatus(parent.roster, reported), contains('En attente'));
      for (final device in [0, 16]) {
        final updated = (await read(device))['directory'];
        final child = (updated['children'] as List).singleWhere(
          (c) => c['id'] == lea,
        );
        expect(child['name'], 'Lili');
        expect(child['verifier'], leaCode);
        expect(child['allowed'], ['org.example.game']);
      }
      final previous = parent.roster!.profileRevision(phone);
      final replacement = base64.encode(List.filled(32, 3));
      parent = await api.edit(parent, (r) {
        r.editProfile(lea, 'Lili', {phone, tablet}, verifier: replacement);
      });
      expect(parent.roster!.profileRevision(phone), isNot(previous));
      for (final device in [0, 16]) {
        final directory = (await read(device))['directory'];
        final codes = {
          for (final child in directory['children'])
            child['id']: child['verifier'],
        };
        expect(codes, {lea: replacement, if (device == 16) zoe: zoeCode});
      }
      parent = await api.edit(parent, (r) => r.assign(tablet, {zoe}));
      final remaining = (await read(16))['directory'];
      expect(remaining['children'].single['id'], zoe);
      await expectLater(read(16, lea), missing);
      expect((await reserve(16, lea))['assigned'], 0);
      final before = parent.roster!.profileRevision(phone);
      parent = await api.edit(parent, (r) => r.removeGroup(zoe));
      expect(parent.roster!.profileRevision(phone), before);
      expect(parent.roster!.profileRevision(tablet), isNull);
      expect(
        profileStatus(parent.roster, {...reported, 'channel': tablet}),
        contains('Retrait en attente'),
      );
      await expectLater(read(16, zoe), missing);
      expect((await read(16))['directory']['children'], isEmpty);
      parent = await api.edit(FamilyAccount.read(parent.save()), (r) {
        r.editProfile(lea, 'Lila', {phone});
      });
      expect((await read(16))['directory']['children'], isEmpty);
      // Reassigning an old group after a removal must replace the empty
      // directory with the group's own grant, including after a reload.
      parent = await api.edit(parent, (r) {
        r.editGroup(null, 'Ancien groupe', {tablet});
      });
      expect((await read(16)).containsKey('directory'), isFalse);
      parent = FamilyAccount.read(parent.save());
      expect(parent.roster!.childOf(tablet), 'Ancien groupe');
      await api.edit(parent, (r) => r.removeDevice(tablet));
      await expectLater(read(16), missing);
      expect((await read(0))['directory']['children'].single['id'], lea);
    },
  );

  test(
    'La tablette ajoutée plus tard reçoit le catalogue du téléphone',
    () async {
      final port = await _startRelay();
      final api = FamilyApi(
        'https://relay.example',
        FamilyApi.generateCode(),
        transport: (uri, auth, body) => familyHttp(
          uri.replace(scheme: 'http', host: '127.0.0.1', port: port),
          auth,
          body,
        ),
      );
      final route = Uri.parse('http://127.0.0.1:$port/v1/families/apps');
      String auth(int start) {
        final secret = Hmac(
          sha256,
          List.generate(16, (i) => i + start),
        ).convert(utf8.encode('familly/apps/v1/auth'));
        return 'FamillyApps $secret';
      }

      final phone = _phone['channel']!;
      final tablet = _tablet['channel']!;
      var parent = await api.create('Parent', [
        {..._phone, 'name': 'Téléphone'},
        {..._tablet, 'platform': 'android', 'name': 'Tablette'},
      ]);
      parent = await api.edit(parent, (r) => r.editGroup(null, 'Lou', {phone}));
      final group = parent.roster!.groups.keys.single;
      final initial = await familyHttp(route, auth(0), null);
      await familyHttp(route, auth(0), {
        'grant': initial['grant'],
        'catalog': 'opaque',
      });
      await expectLater(
        familyHttp(route, auth(16), null),
        throwsA(isA<FamilyError>().having((e) => e.status, 'HTTP', 404)),
      );
      parent = await api.edit(
        parent,
        (r) => r.editGroup(group, 'Lou', {phone, tablet}),
      );
      final joined = await familyHttp(route, auth(16), null);
      expect((joined['catalogs'] as Map).values.single, 'opaque');
      expect(joined['grant'], isNot(initial['grant']));

      // Exercise the same HTTP route and member credentials as both Androids.
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<FamilyJson> reserve(int device) =>
          _reserve(client, route, auth(device));

      final reservations = await Future.wait([reserve(0), reserve(16)]);
      parent = await api.refresh(parent);
      final balance = parent.budgets[group]!;
      expect(balance['minutes'], 30);
      expect(reservations.map((r) => r['id']), everyElement(group));
      expect(reservations.map((r) => r['lease']).toSet(), hasLength(2));
      final reserved = reservations
          .where((r) => r['renewAt'] == balance['renewAt'])
          .fold<int>(0, (total, r) => total + (r['credit'] as int));
      expect(balance['charged'], reserved);
      expect(reservations.map((r) => r['credit']), everyElement(isPositive));

      final live = await api.watchTime(parent);
      final reset = await api.resetTime(parent, group, live: live);
      expect(reset.save(), parent.save());
      expect(reset.budgets[group], {...balance, 'charged': 0});
      expect((await api.refresh(reset)).budgets, reset.budgets);
      final after = await api.watchTime(reset, live.revision);
      expect(after.revision, isNot(live.revision));
      expect(after.budgets[group]!['charged'], 0);
      expect(after.budgets[group]!['running'], isEmpty);

      parent = await api.edit(
        parent,
        (r) => r.editGroup(null, 'Sam', {tablet}),
      );
      expect((await familyHttp(route, auth(16), null))['catalogs'], isEmpty);
      expect((await familyHttp(route, auth(0), null))['catalogs'], isEmpty);
      expect((await api.refresh(parent)).roster!.childOf(tablet), 'Sam');
      await expectLater(
        api.resetTime(reset, group),
        throwsA(isA<FamilyError>().having((e) => e.status, 'HTTP', 409)),
      );
    },
  );

  test(
    'Le même code permet aux deux parents de retrouver la famille restaurée',
    () async {
      var port = await _startRelay();
      final api = FamilyApi(
        'https://relay.example',
        FamilyApi.generateCode(),
        transport: (uri, auth, body) => familyHttp(
          uri.replace(scheme: 'http', host: '127.0.0.1', port: port),
          auth,
          body,
        ),
      );
      final parent = await api.create('Lou', [
        {..._phone, 'name': 'Maison'},
      ]);
      final key = await api.verifyInvitation();
      final waiting = await api.refresh(await api.prepare(key, 'Sam'));
      final request = await api.refresh(parent);
      final latest = await api.edit(
        request,
        (r) => r.editGroup(null, 'Noé', {_phone['channel']!}),
        join: request.pending.single,
        approve: true,
      );
      final granted = await api.refresh(waiting);
      expect(granted.approved, isTrue);
      expect(granted.roster, isNull);

      // Replace the server with an empty database, keeping the phones' keys.
      port = await _startRelay();
      await expectLater(api.restore(waiting), throwsA(isA<FamilyError>()));
      await expectLater(api.restore(granted), throwsA(isA<FamilyError>()));
      await api.restore(FamilyAccount.read(latest.save()));
      await expectLater(
        api.restore(parent),
        throwsA(isA<FamilyError>().having((e) => e.status, 'HTTP', 409)),
      );
      expect(await api.verifyInvitation(), key);
      final second = await api.refresh(granted);
      expect(second.roster!.version, latest.roster!.version);
      expect(second.roster!.toJson(), latest.roster!.toJson());
      await api.edit(second, (r) => r.removeGroup(r.groups.keys.single));
      expect((await api.refresh(latest)).roster!.groups, isEmpty);
    },
  );

  test(
    'Deux parents associent un téléphone et une tablette au même enfant',
    () async {
      final port = await _startRelay();
      FamilyApi client(String code) => FamilyApi(
        'https://relay.example',
        code,
        transport: (uri, auth, body) => familyHttp(
          uri.replace(scheme: 'http', host: '127.0.0.1', port: port),
          auth,
          body,
        ),
      );
      final firstPhone = client(FamilyApi.generateCode());
      var first = await firstPhone.create('Lou', []);
      final otherPhone = client(first.displayCode);
      final invitation = await otherPhone.verifyInvitation();

      Future<FamilyAccount> apply(
        String name, {
        Map<String, String>? child,
      }) async {
        final applicant = client(first.displayCode);
        final prepared = await applicant.prepare(
          invitation,
          name,
          child: child,
        );
        final sent = await applicant.refresh(prepared);
        // Reopen local storage as the phone would after a restart.
        final waiting = await applicant.refresh(
          FamilyAccount.read(sent.save()),
        );
        expect(waiting.waiting, isTrue);
        expect(waiting.approved, isFalse);
        _expectNoParentAccess(waiting);
        return waiting;
      }

      var second = await apply('Sam');
      first = await firstPhone.refresh(first);
      final request = first.pending.single;
      expect(request.parent, isTrue);
      expect(request.verifier, second.verifier);
      expect(first.roster!.parents, {first.id: 'Lou'});
      first = await firstPhone.edit(
        first,
        (_) {},
        join: request,
        approve: true,
      );
      second = await otherPhone.refresh(second);
      expect(second.approved, isTrue);
      second = await otherPhone.refresh(FamilyAccount.read(second.save()));
      expect(second.roster!.parents, {first.id: 'Lou', second.id: 'Sam'});

      final phone = await apply('Téléphone', child: _phone);
      final tablet = await apply('Tablette', child: _tablet);
      final unknown = await apply('Inconnu');
      first = await firstPhone.refresh(first);
      second = await otherPhone.refresh(second);
      FamilyJoin proposal(FamilyAccount parent, FamilyAccount member) =>
          parent.pending.singleWhere((item) => item.id == member.id);

      first = await firstPhone.edit(
        first,
        (_) {},
        join: proposal(first, phone),
        approve: true,
        newGroup: 'Noé',
      );
      // Both parents read the same version. The second must reload before editing.
      await expectLater(
        otherPhone.edit(
          second,
          (_) {},
          join: proposal(second, tablet),
          approve: true,
          newGroup: 'Autre',
        ),
        throwsA(isA<FamilyError>().having((e) => e.status, 'HTTP', 409)),
      );
      expect((await client(tablet.code).refresh(tablet)).waiting, isTrue);
      second = await otherPhone.refresh(second);
      final group = second.roster!.groups.keys.single;
      second = await otherPhone.edit(
        second,
        (_) {},
        join: proposal(second, tablet),
        approve: true,
        group: group,
      );
      second = await otherPhone.edit(
        second,
        (_) {},
        join: proposal(second, unknown),
      );
      first = await firstPhone.refresh(first);
      expect(first.pending, isEmpty);
      expect(first.roster!.toJson(), second.roster!.toJson());
      expect(first.roster!.groups, {group: 'Noé'});
      expect(first.roster!.assignments, {
        _phone['channel']!: group,
        _tablet['channel']!: group,
      });
      expect(first.roster!.parents, {first.id: 'Lou', second.id: 'Sam'});

      for (final child in [phone, tablet]) {
        final accepted = await client(child.code).refresh(child);
        expect(accepted.approved, isTrue);
        expect(accepted.parent, isFalse);
        _expectNoParentAccess(accepted);
        _expectNoParentAccess(
          await client(child.code).refresh(FamilyAccount.read(accepted.save())),
        );
      }
      final denied = await client(unknown.code).refresh(unknown);
      expect(denied.denied, isTrue);
      expect(denied.approved, isFalse);
      _expectNoParentAccess(denied);
    },
  );
}
