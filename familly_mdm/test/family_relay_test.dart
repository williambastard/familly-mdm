import 'dart:convert';
import 'dart:io';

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

void main() {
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
