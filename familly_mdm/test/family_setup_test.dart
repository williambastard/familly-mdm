import 'dart:convert';

import 'package:familly_mdm/components.dart';
import 'package:familly_mdm/family.dart';
import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _password = 'un mot de passe de test';
const _code = 'ABCD-EFGH-JKLM-NPQR-STUV';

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

  Future<FamilyJson> transport(Uri uri, String auth, FamilyJson? body) async {
    calls.add(uri);
    final id = uri.pathSegments[2];
    final path = uri.pathSegments.skip(3).toList();
    if (path.isEmpty && body != null && family == null) {
      family = body;
      familyId = id;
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
        reply = body['decisions'].single['reply'];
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
  String? saved;

  Future<void> start(
    WidgetTester tester,
    _Relay relay, {
    required bool parent,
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
          'ios': parent,
          'server': created ? defaultFamilyServer : '',
        };
      }
      calls.add(call.method);
      switch (call.method) {
        case 'create':
          cleanup = call.arguments['cleanup'] == true;
          created = true;
          managedSetup = call.arguments['deferFinish'] == true;
          expect(call.arguments['parent'], parent);
          expect(call.arguments['password'], _password);
          return null;
        case 'familyDevices':
          expect(parent, isFalse);
          return [
            {
              'code': '0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45',
              'channel': 'be45cb2605bf36bebde684841a28f0fd',
              'platform': 'android',
            },
          ];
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
    if (parent) await _tap(tester, 'Parent');
    final fields = find.byType(TextField);
    await tester.enterText(fields.first, _password);
    await tester.enterText(fields.last, _password);
    await _tap(tester, 'Continuer vers le code Famille');
    expect(calls, isEmpty);
    await tester.enterText(_dialogFields.first, parent ? 'Camille' : 'École');
  }
}

Finder get _dialogFields => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(TextField),
);

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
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
      await phone.start(tester, relay, parent: true);
      await _tap(tester, 'Créer une famille');
      await _tap(tester, 'Créer');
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
