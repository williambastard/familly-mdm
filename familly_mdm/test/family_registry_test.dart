import 'dart:convert';

import 'package:familly_mdm/family.dart';
import 'package:flutter_test/flutter_test.dart';

const phone = {
  'channel': 'be45cb2605bf36bebde684841a28f0fd',
  'code': '0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45',
  'name': 'Téléphone de Lou',
  'platform': 'android',
};

void main() {
  late FamilyJson relay;
  late FamilyApi api;
  late FamilyAccount parent;
  late List<FamilyJson> messages;
  setUp(() async {
    messages = [];
    api = FamilyApi(
      defaultFamilyServer,
      FamilyApi.generateCode(),
      transport: (uri, auth, body) async {
        if (body != null) {
          messages.add(body);
          if (uri.pathSegments.length == 3) {
            relay = {...body, 'version': 1, 'pending': <FamilyJson>[]};
          } else if (uri.path.endsWith('/roster')) {
            relay['roster'] = body['roster'];
            relay['version']++;
          } else {
            relay['pending'].add({
              'payload': body['payload'],
              'id': uri.pathSegments.last,
            });
          }
          return {};
        }
        return relay;
      },
    );
    parent = await api.create('Appareil parent', [phone]);
  });

  test(
    'La création importe les associations sans envoyer les secrets en clair',
    () async {
      final restored = FamilyAccount.read(parent.save());
      expect(restored.roster!.devices[phone['channel']], phone);
      expect(FamilyApi.checkedCode(parent.displayCode.toLowerCase()), api.code);
      final pub = await api.verifyInvitation();
      final pending = await api.prepare(pub, phone['name']!, child: phone);
      await api.refresh(pending);
      final json = jsonEncode(messages);
      for (final value in [
        parent.code,
        phone['code'],
        phone['name'],
        jsonDecode(parent.save())['master'],
        jsonDecode(pending.save())['seed'],
      ]) {
        expect(json, isNot(contains(value)));
      }
    },
  );

  test('Un appareil ne peut appartenir qu’à un groupe et reste associé après suppression du groupe', () async {
    final channel = phone['channel']!;
    final first = await api.edit(
      parent,
      (r) => r.editGroup(null, 'Lou', {channel}),
    );
    final second = await api.edit(
      first,
      (r) => r.editGroup(null, 'Noé', {channel}),
    );
    expect(first.roster!.childOf(channel), 'Lou');
    expect(second.roster!.childOf(channel), 'Noé');
    expect(second.roster!.assignments, hasLength(1));
    expect(second.roster!.devices, hasLength(1));
    await expectLater(
      api.edit(second, (r) => r.editGroup(null, 'LOU', {})),
      throwsA(isA<FamilyError>()),
    );
    final third = await api.edit(
      second,
      (r) => r.removeGroup(r.assignments[channel]!),
    );
    expect(third.roster!.assignments, isEmpty);
    expect(third.roster!.devices[channel], phone);
    final last = await api.edit(third, (r) => r.removeDevice(channel));
    expect(last.roster!.devices, isEmpty);
    expect((await api.refresh(first)).roster!.devices, isEmpty);
  });

  test('Une invitation altérée ou une association dont la clé est incorrecte est refusée', () async {
    final pub = await api.verifyInvitation();
    relay['publicKeyTag'] = '0' * 64;
    await expectLater(api.verifyInvitation(), throwsA(isA<FamilyError>()));
    await expectLater(
      api.prepare(pub, phone['name']!, child: {...phone, 'channel': 'f' * 32}),
      throwsFormatException,
    );
    expect(messages, hasLength(1));
  });

  test(
    'Une demande invalide ne bloque pas la validation des autres téléphones',
    () async {
      relay['pending'].add({'id': 'a' * 32, 'payload': 'AAAA'});
      final pub = await api.verifyInvitation();
      final applicant = await api.prepare(pub, 'Autre parent');
      await api.refresh(applicant);
      final loaded = await api.refresh(parent);
      expect(loaded.pending.first.valid, isFalse);
      expect(loaded.pending.last.parent, isTrue);
      expect(loaded.pending.last.verifier, applicant.verifier);
      await expectLater(
        api.edit(loaded, (_) {}, join: loaded.pending.first, approve: true),
        throwsFormatException,
      );
      expect(loaded.roster!.parents, hasLength(1));
    },
  );

  test(
    'Un registre ancien ne remplace jamais une version déjà synchronisée',
    () async {
      final newer = await api.edit(parent, (r) => r.editGroup(null, 'Lou', {}));
      relay['version'] = 1;
      await expectLater(api.refresh(newer), throwsFormatException);
      expect(newer.roster!.groups.values.single, 'Lou');
    },
  );
}
