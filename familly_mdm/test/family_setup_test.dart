import 'dart:convert';

import 'package:familly_mdm/components.dart';
import 'package:familly_mdm/family.dart';
import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'fake_camera.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _password = 'un mot de passe de test';
const _code = 'ABCD-EFGH-JKLM-NPQR-STUV';
const _device = {
  'code': '0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45',
  'channel': 'be45cb2605bf36bebde684841a28f0fd',
  'platform': 'android',
};

// Keep the real invitation, encrypted join request and grant in the widget flow.
class _Relay {
  final calls = <Uri>[];
  FamilyJson? family;
  String? familyId;
  FamilyJson? proposal;
  String? reply;
  var version = 1;
  final submissions = <String>[];
  bool offline = false;
  bool supportsCreation = true;
  bool unavailable = false;

  Future<FamilyJson> transport(Uri uri, String auth, FamilyJson? body) async {
    calls.add(uri);
    if (unavailable) throw const FamilyError('Pas de réseau.');
    final id = uri.pathSegments[2];
    final path = uri.pathSegments.skip(3).toList();
    if (path.isEmpty && body != null && family == null) {
      if (!supportsCreation) {
        throw const FamilyError('Famille introuvable.', 404);
      }
      family = body;
      familyId = id;
      version = body['version'] ?? 1;
      return {};
    }
    if (family == null || familyId != id) {
      throw const FamilyError('Famille introuvable.', 404);
    }
    final data = family!;
    if (auth == 'FamillyJoin ${data['joinToken']}') {
      if (path.isEmpty) {
        return {
          'publicKey': data['publicKey'],
          'publicKeyTag': data['publicKeyTag'],
        };
      }
      if (path.first == 'joins') {
        if (body == null) return {'reply': reply};
        submissions.add(body['payload']);
        if (offline) throw const FamilyError('Pas de réseau.');
        proposal = {'id': path.last, 'payload': body['payload']};
        return {};
      }
    }
    if (auth.startsWith('FamillyParent ')) {
      if (path.isEmpty && body == null) {
        return {
          'version': version,
          'roster': data['roster'],
          'pending': [?proposal],
        };
      }
      if (path.single == 'roster' && body != null) {
        data['roster'] = body['roster'];
        if (body['decisions'].isNotEmpty) {
          reply = body['decisions'].single['reply'];
        }
        proposal = null;
        version++;
        return {};
      }
    }
    throw const FamilyError('Opération inattendue.');
  }
}

class _Phone {
  final calls = <String>[];
  bool cleanup = false;
  bool created = false;
  bool managedSetup = false;
  bool cameraAllowed = true;
  String? saved;
  List<Map<String, String>> devices = [];

  Future<void> start(
    WidgetTester tester,
    _Relay relay, {
    required bool parent,
    bool createFamily = false,
    bool parentOnly = false,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'state') {
        return {
          'familySupported': true,
          'familySetupPending': managedSetup,
          'linked': created && !parent,
          'guarded': false,
          'autoUpdates': true,
          'configured': created,
          'admin': created,
          'owner': !parent,
          'parent': parent,
          'ios': parent && !parentOnly,
          'parentOnly': parentOnly,
          'children': devices,
          'server': created ? defaultFamilyServer : '',
        };
      }
      calls.add(call.method);
      switch (call.method) {
        case 'requestPairCamera':
          return cameraAllowed;
        case 'create':
          cleanup = call.arguments['cleanup'] == true;
          created = true;
          managedSetup = call.arguments['deferFinish'] == true;
          expect(call.arguments['parent'], parent);
          expect(call.arguments['password'], _password);
          return null;
        case 'familyDevices':
          return parent ? devices : [_device];
        case 'familyApply':
          expect(call.arguments['removeChannels'], isEmpty);
          expect(call.arguments['devices'], devices);
          return null;
        case 'familySetupComplete':
          expect(managedSetup, isTrue);
          expect(relay.proposal, isNotNull);
          managedSetup = false;
          return null;
        case 'familyWrite':
          saved = call.arguments['json'];
          return null;
        case 'familyRead':
          return saved;
        default:
          fail('Action inattendue ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(
      MaterialApp(
        theme: familyTheme(),
        home: FamilyHome(familyTransport: relay.transport),
      ),
    );
    await tester.pumpAndSettle();
    if (created) return;
    if (parentOnly) {
      expect(find.text('Créer un code Famille'), findsOneWidget);
      expect(find.text('J’ai déjà un code'), findsOneWidget);
      expect(find.text('Enfant'), findsNothing);
    } else if (parent) {
      await _tap(tester, 'Parent');
    }
    final fields = find.byType(TextField);
    await tester.enterText(fields.first, _password);
    await tester.enterText(fields.last, _password);
    await _tap(
      tester,
      !parent
          ? 'Continuer vers le code Famille'
          : createFamily
          ? 'Créer un code Famille'
          : 'J’ai déjà un code',
    );
    expect(calls, isEmpty);
    await tester.enterText(_dialogFields.first, parent ? 'Camille' : 'École');
  }
}

Finder get _dialogFields => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(TextField),
);

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  for (final scenario in ['normal', 'code périmé', 'autre appareil']) {
    testWidgets(
      'Un Android enfant doit faire valider sa propre session famille · $scenario',
      (tester) async {
        const console = MethodChannel('org.familly.mdm/parent');
        final relay = _Relay();
        final api = FamilyApi(
          defaultFamilyServer,
          _code,
          transport: relay.transport,
        );
        final first = await api.create('Camille', [
          {..._device, 'name': 'Maison'},
        ]);
        final recovery = scenario != 'normal';
        final oldCode = recovery ? 'A' * 20 : _code;
        var child = jsonEncode({
          'name': 'Maison',
          'parent': false,
          'code': oldCode,
          'server': defaultFamilyServer,
          'id': '0' * 32,
        });
        final messenger = tester.binding.defaultBinaryMessenger;
        var admin = true;
        String? saved;
        List devices = [];
        final localCalls = <String>[];
        messenger.setMockMethodCallHandler(_channel, (call) async {
          localCalls.add(call.method);
          switch (call.method) {
            case 'state':
              return {
                'configured': true,
                'admin': admin,
                'owner': true,
                'parent': false,
                'familySupported': true,
                'familyConsoleAvailable': admin,
                'familyConsoleEnrolled': saved != null,
                'linked': true,
                'guarded': true,
              };
            case 'familyRead':
              return child;
            case 'familyDevices':
              expect(call.arguments['existingOnly'], isTrue);
              return [
                if (scenario == 'autre appareil')
                  {..._device, 'channel': 'b' * 32}
                else
                  _device,
              ];
            case 'familyWrite':
              child = call.arguments['json'];
              return null;
            case 'lock':
              admin = false;
              return null;
            default:
              fail('Commande locale imprévue ${call.method}');
          }
        });
        messenger.setMockMethodCallHandler(console, (call) async {
          expect(admin, isTrue);
          switch (call.method) {
            case 'state':
              return {
                'configured': true,
                'admin': true,
                'parent': true,
                'parentOnly': true,
                'familySupported': true,
                'familyConsoleAvailable': true,
                'children': devices,
                'adminRemainingMs': 90000,
              };
            case 'familyRead':
              return saved;
            case 'familyWrite':
              saved = call.arguments['json'];
              return null;
            case 'familyApply':
              devices = call.arguments['devices'];
              return null;
            default:
              fail('Commande parent imprévue ${call.method}');
          }
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(_channel, null);
          messenger.setMockMethodCallHandler(console, null);
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: familyTheme(),
            home: FamilyHome(familyTransport: relay.transport),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Applications'), findsOneWidget);
        await _tap(tester, 'Ma famille');
        expect(find.text('Téléphones'), findsOneWidget);
        await _tap(tester, 'Accéder à la famille de cet appareil');
        await _tap(tester, 'Envoyer la demande');
        if (recovery) {
          expect(find.text('Retrouver ma famille'), findsOneWidget);
          expect(saved, isNull);
          expect(relay.proposal, isNull);
          expect(
            tester.widget<TextField>(_dialogFields.first).controller!.text,
            'Parent · Maison',
          );
          await tester.enterText(_dialogFields.last, oldCode);
          await _tap(tester, 'Rejoindre');
          expect(find.text('Famille introuvable.'), findsOneWidget);
          expect(saved, isNull);
          await tester.enterText(_dialogFields.last, _code);
          await _tap(tester, 'Rejoindre');
          expect(FamilyAccount.read(child).code, oldCode);
          expect(localCalls, isNot(contains('familyWrite')));
        }
        expect(find.text('Validation en attente'), findsOneWidget);
        expect(devices, isEmpty);
        expect(FamilyAccount.read(saved!).waiting, isTrue);
        final pending = await api.refresh(first);
        expect(pending.pending.single.parent, isTrue);
        await api.edit(
          pending,
          (_) {},
          join: pending.pending.single,
          approve: true,
        );
        await _tap(tester, 'Vérifier la validation');
        expect(
          FamilyAccount.read(saved!).roster!.names.values,
          contains('Maison'),
        );
        expect(devices.single['channel'], _device['channel']);
        await _tap(tester, 'Cet appareil');
        expect(find.text('Applications'), findsOneWidget);
        expect(find.text('Téléphones'), findsNothing);
        await _tap(tester, 'Ma famille');
        await tester.tap(find.byTooltip('Verrouiller'));
        await tester.pumpAndSettle();
        expect(find.text('Espace parent'), findsOneWidget);
        expect(find.text('Téléphones'), findsNothing);
        final repaired = scenario == 'code périmé';
        expect(localCalls.toSet(), {
          'state',
          'familyRead',
          'lock',
          if (recovery) 'familyDevices',
          if (repaired) 'familyWrite',
        });
        expect(
          FamilyAccount.read(child).code,
          repaired ? FamilyApi.checkedCode(_code) : oldCode,
        );
        expect(FamilyAccount.read(child).parent, isFalse);
        expect(FamilyAccount.read(child).id, '0' * 32);
        expect(FamilyAccount.read(saved!).reconnectChildId, isNull);
        expect(jsonDecode(child), isNot(contains('master')));
      },
    );
  }

  testWidgets('Familly Parent crée une famille directement sur Android', (
    tester,
  ) async {
    final phone = _Phone();
    await phone.start(
      tester,
      _Relay(),
      parent: true,
      parentOnly: true,
      createFamily: true,
    );
    await _tap(tester, 'Générer le code');
    expect(phone.created, isTrue);
    expect(phone.cleanup, isFalse);
    expect(find.byType(PairingQrCode), findsOneWidget);
  });

  testWidgets(
    'Après redémarrage, le QR du parent préremplit la demande de l’enfant sans l’envoyer',
    (tester) async {
      final camera = useFakeCamera();
      final relay = _Relay();
      final first = _Phone();
      await first.start(tester, relay, parent: true, createFamily: true);
      await _tap(tester, 'Générer le code');
      final stored = FamilyAccount.read(first.saved!);
      final qr = find.byType(PairingQrCode);
      expect(tester.widget<PairingQrCode>(qr).code, stored.displayCode);

      await tester.pumpWidget(const SizedBox.shrink());
      await first.start(tester, relay, parent: true);
      await _tap(tester, 'Téléphones');
      await _tap(tester, 'Code Famille');
      tester.view.physicalSize = const Size(320, 568);
      await tester.pumpAndSettle();
      final data = tester.widget<PairingQrCode>(qr).code;
      expect(data, stored.displayCode);
      expect(find.text(data), findsOneWidget);
      expect(tester.getSize(find.byType(QrImageView)).aspectRatio, 1);
      expect(tester.getCenter(find.byType(QrImageView)).dx, 160);
      expect(first.calls.where((v) => v == 'familyWrite'), hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());

      final child = _Phone();
      await child.start(tester, relay, parent: false);
      final before = relay.calls.length;
      await _tap(tester, 'Scanner le QR code');
      expect(camera.running, isTrue);
      for (final invalid in [
        _device['code']!,
        'https://example.org/',
        '0' * 20,
      ]) {
        camera.read(invalid);
        await tester.pumpAndSettle();
        expect(find.textContaining('QR code non reconnu'), findsOneWidget);
      }
      camera.read(data);
      camera.read(data);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(camera.running, isFalse);
      expect(child.calls, ['requestPairCamera']);
      expect(relay.calls, hasLength(before));
      expect(child.saved, isNull);
      final field = tester.widget<TextField>(_dialogFields.last);
      expect(field.controller!.text, data);
      expect(field.obscureText, isTrue);
      expect(find.text(defaultFamilyServer), findsOneWidget);
      await _tap(tester, 'Rejoindre');
      expect(FamilyAccount.read(child.saved!).code, stored.code);
      expect(relay.submissions, hasLength(1));
      expect(find.text('Validation en attente'), findsOneWidget);
      expect(qr, findsNothing);
    },
  );

  testWidgets('Après un refus de caméra, le code reste saisissable', (
    tester,
  ) async {
    final relay = _Relay();
    final api = FamilyApi(
      defaultFamilyServer,
      _code,
      transport: relay.transport,
    );
    await api.create('Zoé', []);
    final phone = _Phone()..cameraAllowed = false;
    await phone.start(tester, relay, parent: false);
    await _tap(tester, 'Scanner le QR code');
    expect(find.textContaining('Accès à la caméra refusé'), findsOneWidget);
    expect(phone.calls, ['requestPairCamera']);
    await tester.enterText(_dialogFields.last, _code);
    await _tap(tester, 'Rejoindre');
    expect(find.text('Validation en attente'), findsOneWidget);
  });

  testWidgets(
    'Un code absent ou inconnu ne déclenche ni création ni nettoyage',
    (tester) async {
      final relay = _Relay();
      final phone = _Phone();
      await phone.start(tester, relay, parent: false);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      await _tap(tester, 'Rejoindre');
      expect(find.textContaining('20 caractères.'), findsOneWidget);
      expect(relay.calls, isEmpty);
      expect(phone.calls, isEmpty);
      await tester.enterText(_dialogFields.last, _code);
      await _tap(tester, 'Rejoindre');
      expect(find.text('Famille introuvable.'), findsOneWidget);
      expect(find.text('Créer un code Famille'), findsNothing);
      expect(find.text('Générer le code'), findsNothing);
      expect(
        tester.widget<TextField>(_dialogFields.last).controller!.text,
        _code,
      );
      expect(relay.calls, hasLength(1));
      expect(phone.calls, isEmpty);
      expect(phone.created, isFalse);
      expect(phone.cleanup, isFalse);
    },
  );

  testWidgets(
    'Le premier parent enregistre la famille avant de montrer son code',
    (tester) async {
      final relay = _Relay();
      final phone = _Phone();
      await phone.start(tester, relay, parent: true, createFamily: true);
      expect(_dialogFields, findsOneWidget);
      await _tap(tester, 'Générer le code');
      expect(phone.calls, ['create', 'familyWrite']);
      final stored = FamilyAccount.read(phone.saved!);
      expect(stored.approved, isTrue);
      expect(stored.roster!.parents, {stored.id: 'Camille'});
      expect(find.text(stored.displayCode), findsOneWidget);
      expect(jsonEncode(relay.family), isNot(contains(stored.code)));
      await tester.tap(find.text('Fermer'));
      await tester.pumpAndSettle();
      expect(find.text(stored.displayCode), findsNothing);
    },
  );

  testWidgets(
    'Après un code inconnu, le parent peut générer un autre code sans tout ressaisir',
    (tester) async {
      final relay = _Relay();
      final phone = _Phone();
      await phone.start(tester, relay, parent: true);
      await tester.enterText(_dialogFields.last, _code);
      await _tap(tester, 'Options avancées');
      await tester.enterText(_dialogFields.last, 'https://famille.example');
      await _tap(tester, 'Rejoindre');
      expect(find.text('Famille introuvable.'), findsOneWidget);
      expect(phone.calls, isEmpty);
      expect(relay.family, isNull);
      await _tap(tester, 'Créer un code Famille');
      expect(find.text('Famille introuvable.'), findsNothing);
      expect(relay.calls, hasLength(1));
      expect(phone.calls, isEmpty);
      await _tap(tester, 'Générer le code');
      final stored = FamilyAccount.read(phone.saved!);
      expect(stored.name, 'Camille');
      expect(stored.server, 'https://famille.example');
      expect(stored.displayCode, isNot(_code));
      expect(find.text(stored.displayCode), findsOneWidget);
      expect(relay.calls, hasLength(2));
      expect(relay.calls.first.path, isNot(relay.calls.last.path));
      expect(phone.calls, ['create', 'familyWrite']);
    },
  );

  testWidgets(
    'Un parent déjà configuré peut créer un code et réessayer si le relais refuse',
    (tester) async {
      final relay = _Relay()..supportsCreation = false;
      final phone = _Phone()..created = true;
      await phone.start(tester, relay, parent: true);
      expect(find.text('Créer un code Famille'), findsOneWidget);
      await _tap(tester, 'Téléphones');
      await _tap(tester, 'Créer un code Famille');
      await tester.enterText(_dialogFields, 'Papa');
      await _tap(tester, 'Générer le code');
      expect(find.textContaining('Ce relais ne permet pas'), findsOneWidget);
      expect(phone.saved, isNull);
      expect(phone.calls, ['familyRead', 'familyDevices']);
      relay.supportsCreation = true;
      await _tap(tester, 'Générer le code');
      final stored = FamilyAccount.read(phone.saved!);
      expect(stored.name, 'Papa');
      expect(phone.calls, [
        'familyRead',
        'familyDevices',
        'familyDevices',
        'familyWrite',
      ]);
      expect(find.text(stored.displayCode), findsOneWidget);
      await _tap(tester, 'Fermer');
      expect(find.text('Créer un code Famille'), findsNothing);
      await _tap(tester, 'Code Famille');
      expect(find.text(stored.displayCode), findsOneWidget);
    },
  );

  testWidgets(
    'Un parent peut restaurer son code et ses groupes avec sa copie locale',
    (tester) async {
      final relay = _Relay();
      final api = FamilyApi(
        defaultFamilyServer,
        _code,
        transport: relay.transport,
      );
      final devices = [
        {..._device, 'name': 'Maison'},
      ];
      final first = await api.create('Camille', devices);
      final grouped = await api.edit(
        first,
        (r) => r.editGroup(null, 'Lou', {_device['channel']!}),
      );
      final phone = _Phone()
        ..created = true
        ..devices = devices
        ..saved = grouped.save();
      final key = await api.verifyInvitation();
      relay.family = null;
      await phone.start(tester, relay, parent: true);
      await _tap(tester, 'Téléphones');
      await _tap(tester, 'Restaurer le code Famille');
      await _tap(tester, 'Annuler');
      expect(relay.family, isNull);
      await _tap(tester, 'Restaurer le code Famille');
      await _tap(tester, 'Restaurer');
      expect(phone.saved, grouped.save());
      expect(phone.calls, isNot(contains('familyWrite')));
      expect(await api.verifyInvitation(), key);
      expect(
        (await api.refresh(first)).roster!.toJson(),
        grouped.roster!.toJson(),
      );
      expect(find.text('Restaurer le code Famille'), findsNothing);
      await _tap(tester, 'Code Famille');
      expect(
        tester.widget<PairingQrCode>(find.byType(PairingQrCode)).code,
        _code,
      );
    },
  );

  testWidgets(
    'Le parent confirme le remplacement d’une famille disparue sans perdre ses groupes',
    (tester) async {
      final relay = _Relay();
      final api = FamilyApi(
        defaultFamilyServer,
        _code,
        transport: relay.transport,
      );
      final phone = _Phone()
        ..created = true
        ..devices = [
          {..._device, 'name': 'Maison'},
        ];
      final first = await api.create('Camille', phone.devices);
      final grouped = await api.edit(
        first,
        (r) => r.editGroup(null, 'Lou', {_device['channel']!}),
      );
      phone.saved = grouped.save();
      relay.family = null;
      await phone.start(tester, relay, parent: true);
      await _tap(tester, 'Téléphones');
      expect(find.text('Ancien code Famille'), findsOneWidget);
      await tester.tap(find.text('Ancien code Famille'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsNothing);
      expect(find.text(grouped.displayCode), findsOneWidget);
      await _tap(tester, 'Fermer');
      await _tap(tester, 'Créer un code Famille');
      expect(
        tester.widget<TextField>(_dialogFields).controller!.text,
        'Camille',
      );
      await _tap(tester, 'Générer le code');
      expect(relay.family, isNull);
      expect(phone.saved, grouped.save());
      await _tap(tester, 'Remplacer la famille sur ce téléphone');
      relay.supportsCreation = false;
      await _tap(tester, 'Générer le code');
      expect(phone.saved, grouped.save());
      expect(phone.calls, isNot(contains('familyWrite')));
      relay.supportsCreation = true;
      await _tap(tester, 'Générer le code');
      final stored = FamilyAccount.read(phone.saved!);
      expect(stored.displayCode, isNot(_code));
      expect(find.text(stored.displayCode), findsOneWidget);
      expect(
        tester.widget<PairingQrCode>(find.byType(PairingQrCode)).code,
        stored.displayCode,
      );
      expect(stored.roster!.childOf(_device['channel']!), 'Lou');
      expect(stored.roster!.devices.values, phone.devices);
      expect(stored.roster!.parents, {stored.id: 'Camille'});
      final other = FamilyApi(
        stored.server,
        stored.code,
        transport: relay.transport,
      );
      expect(await other.verifyInvitation(), isNotEmpty);
    },
  );

  testWidgets(
    'Un autre parent peut rejoindre la famille recréée après confirmation',
    (tester) async {
      final relay = _Relay();
      final original = FamilyApi(
        defaultFamilyServer,
        _code,
        transport: relay.transport,
      );
      final old = await original.create('Camille', []);
      final phone = _Phone()
        ..created = true
        ..saved = old.save();
      relay.family = null;
      final replacement = FamilyApi(
        defaultFamilyServer,
        FamilyApi.generateCode(),
        transport: relay.transport,
      );
      final parent = await replacement.create('Lou', []);
      await phone.start(tester, relay, parent: true);
      await _tap(tester, 'Téléphones');
      await _tap(tester, 'Créer un code Famille');
      await _tap(tester, 'Remplacer la famille sur ce téléphone');
      await _tap(tester, 'J’ai déjà un code');
      final camera = useFakeCamera();
      await _tap(tester, 'Scanner le QR code');
      camera.read(parent.code.toLowerCase());
      await tester.pump();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_dialogFields.last).controller!.text,
        parent.displayCode,
      );
      expect(phone.calls, isNot(contains('requestPairCamera')));
      await _tap(tester, 'Rejoindre');
      expect(phone.saved, old.save());
      expect(relay.proposal, isNull);
      await _tap(tester, 'Remplacer la famille sur ce téléphone');
      await _tap(tester, 'Rejoindre');
      final pending = FamilyAccount.read(phone.saved!);
      expect(pending.waiting, isTrue);
      expect(pending.code, parent.code);
      expect(pending.name, 'Camille');
      expect((await replacement.refresh(parent)).pending.single.id, pending.id);
    },
  );

  testWidgets('Une coupure du relais ne déplace ni le code ni les groupes', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final relay = _Relay();
    final api = FamilyApi(
      defaultFamilyServer,
      _code,
      transport: relay.transport,
    );
    final account = await api.create('Camille', []);
    final phone = _Phone()
      ..created = true
      ..saved = account.save();
    await phone.start(tester, relay, parent: true);
    await _tap(tester, 'Téléphones');
    final code = find.text('Code Famille');
    final groups = find.text('Profils enfants');
    final before = (tester.getRect(code), tester.getRect(groups));
    for (final offline in [true, false]) {
      relay.unavailable = offline;
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(
        find.text('Pas de réseau.'),
        offline ? findsOneWidget : findsNothing,
      );
      expect((tester.getRect(code), tester.getRect(groups)), before);
    }
  });

  testWidgets(
    'Une coupure ou une famille qui réapparaît ne remplace pas le code du parent',
    (tester) async {
      final relay = _Relay();
      final api = FamilyApi(
        defaultFamilyServer,
        _code,
        transport: relay.transport,
      );
      final first = await api.create('Camille', []);
      final phone = _Phone()
        ..created = true
        ..saved = first.save();
      relay.unavailable = true;
      await phone.start(tester, relay, parent: true);
      await _tap(tester, 'Téléphones');
      expect(find.text('Pas de réseau.'), findsOneWidget);
      expect(find.text('Créer un code Famille'), findsNothing);
      expect(find.text('Restaurer le code Famille'), findsNothing);
      final saved = relay.family;
      relay.unavailable = false;
      relay.family = null;
      await tester.tap(find.byTooltip('Actualiser la famille'));
      await tester.pumpAndSettle();
      await _tap(tester, 'Créer un code Famille');
      await _tap(tester, 'Remplacer la famille sur ce téléphone');
      relay.family = saved;
      await _tap(tester, 'Générer le code');
      expect(find.textContaining('de nouveau disponible'), findsOneWidget);
      expect(phone.calls, ['familyRead']);
      expect(phone.saved, first.save());
      await _tap(tester, 'Annuler');
      await tester.tap(find.byTooltip('Actualiser la famille'));
      await tester.pumpAndSettle();
      expect(find.text('Créer un code Famille'), findsNothing);
    },
  );

  testWidgets(
    'Un appareil géré reprend son envoi avant de terminer la configuration',
    (tester) async {
      final relay = _Relay();
      final api = FamilyApi(
        defaultFamilyServer,
        _code,
        transport: relay.transport,
      );
      final first = await api.create('Zoé', []);
      final phone = _Phone();
      await phone.start(tester, relay, parent: false);
      await tester.enterText(_dialogFields.last, first.displayCode);
      relay.offline = true;
      await _tap(tester, 'Rejoindre');
      expect(phone.managedSetup, isTrue);
      expect(phone.calls, isNot(contains('familySetupComplete')));
      expect(find.text('Envoi en attente'), findsOneWidget);
      expect(phone.saved, isNotNull);
      expect(FamilyAccount.read(phone.saved!).submitted, isFalse);
      relay.offline = false;
      await _tap(tester, 'Réessayer l’envoi');
      expect(phone.managedSetup, isFalse);
      expect(phone.calls.where((v) => v == 'create'), hasLength(1));
      expect(relay.submissions, hasLength(2));
      expect(relay.submissions.first, relay.submissions.last);
      expect(FamilyAccount.read(phone.saved!).submitted, isTrue);
      expect(FamilyAccount.read(phone.saved!).parent, isFalse);
      expect(find.text('Validation en attente'), findsOneWidget);
      final refreshed = await api.refresh(first);
      expect(refreshed.pending.single.parent, isFalse);
      expect(refreshed.pending.single.device!['name'], 'École');
    },
  );

  testWidgets('Le second parent attend la validation explicite du premier', (
    tester,
  ) async {
    final relay = _Relay();
    final firstApi = FamilyApi(
      defaultFamilyServer,
      _code,
      transport: relay.transport,
    );
    var first = await firstApi.create('Alex', []);
    final phone = _Phone();
    await phone.start(tester, relay, parent: true);
    await tester.enterText(_dialogFields.last, first.displayCode);
    await _tap(tester, 'Rejoindre');
    final waiting = FamilyAccount.read(phone.saved!);
    expect(waiting.waiting, isTrue);
    expect(waiting.roster, isNull);
    expect(jsonDecode(phone.saved!), isNot(contains('master')));
    expect(find.text('Validation en attente'), findsOneWidget);
    expect(find.textContaining(waiting.verifier), findsOneWidget);
    expect(find.text(first.displayCode), findsNothing);
    await _tap(tester, 'Vérifier la validation');
    expect(FamilyAccount.read(phone.saved!).waiting, isTrue);
    first = await firstApi.refresh(first);
    final request = first.pending.single;
    expect(request.verifier, waiting.verifier);
    await firstApi.edit(first, (_) {}, join: request, approve: true);
    await _tap(tester, 'Vérifier la validation');
    final approved = FamilyAccount.read(phone.saved!);
    expect(approved.approved, isTrue);
    expect(approved.roster!.parents, {
      first.id: 'Alex',
      approved.id: 'Camille',
    });
    expect(find.text('Validation en attente'), findsNothing);
  });
}
