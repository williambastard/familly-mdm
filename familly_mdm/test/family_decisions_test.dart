import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:familly_mdm/child_dashboard.dart';
import 'package:familly_mdm/components.dart';
import 'package:familly_mdm/family.dart';
import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _phones = [
  {
    'name': 'Téléphone',
    'channel': 'be45cb2605bf36bebde684841a28f0fd',
    'code': '0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45',
    'platform': 'android',
  },
  {
    'name': 'Tablette',
    'channel': 'fc2e2c73072bfa2bda03ff9307472deb',
    'code': '1011-1213-1415-1617-1819-1a1b-1c1d-1e1f-fc2e',
    'platform': 'android',
  },
];

void main() {
  late List<MethodCall> responses;
  late FamilyJson remote;
  late FamilyAccount local;
  late FamilyApi api;
  final resets = <FamilyJson>[];
  final timeReads = <Completer<FamilyJson>>[];
  Future<FamilyJson> transport(Uri uri, String auth, FamilyJson? body) async {
    if (uri.pathSegments.contains('time-live')) {
      final read = Completer<FamilyJson>();
      timeReads.add(read);
      return read.future;
    }
    if (uri.path.endsWith('/time-reset')) {
      expect(auth, startsWith('FamillyParent '));
      resets.add(body!);
      return {};
    }
    if (body != null) {
      remote = {
        'version': (body['version'] as int? ?? 0) + 1,
        'roster': body['roster'],
        'pending': [],
      };
      return {};
    }
    return remote;
  }

  Future<void> start(
    WidgetTester tester, {
    bool conflict = false,
    bool onlyPhone = false,
    bool sharedTablet = false,
    bool managedTablet = false,
    bool managedPhone = false,
    bool managedRequest = false,
    bool spent = false,
  }) async {
    responses = [];
    resets.clear();
    timeReads.clear();
    api = FamilyApi(
      defaultFamilyServer,
      FamilyApi.generateCode(),
      transport: transport,
    );
    local = (await tester.runAsync(() async {
      final account = await api.create('Parent', _phones);
      if (sharedTablet) {
        return api.edit(account, (r) {
          final id = r.editProfile(
            null,
            'Noé',
            r.devices.keys.toSet(),
            verifier: base64.encode(List.filled(32, 1)),
          );
          r.allowed[id] = {'org.example.agenda'};
          r.editProfile(null, 'Lou', {
            _phones.last['channel']!,
          }, verifier: base64.encode(List.filled(32, 2)));
        });
      }
      return api.edit(
        account,
        (r) => r.editGroup(null, 'Noé', r.devices.keys.toSet()),
      );
    }))!;
    if (spent) {
      remote['budgets'] = {
        local.roster!.groups.keys.single: {
          'minutes': 30,
          'charged': 1800000,
          'renewAt': 1800000000000,
        },
      };
    }
    final requests = [
      for (final (index, phone) in _phones.take(onlyPhone ? 1 : 2).indexed)
        <String, Object?>{
          'channel': phone['channel'],
          'child': phone['name'],
          'id': '12345678-1000-4321-8000-01234567890$index',
          'label': 'Agenda',
          'source': 'play',
          if (managedRequest) 'delivery': 'managed-play',
          'packageName': 'org.example.agenda',
          'sha256': sha256
              .convert(utf8.encode('play:org.example.agenda'))
              .toString(),
          'size': 0,
          'signerSha256': '',
          'version': '',
          'status': 'pending',
          'createdAt': 42,
        },
    ];
    bool unlocked = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'state':
          return {
            'configured': true,
            'parent': true,
            'ios': true,
            'admin': unlocked,
            'relay': true,
            'familySupported': true,
            'children': unlocked
                ? [
                    {..._phones.first, 'managedPlay': managedPhone},
                    {..._phones.last, 'managedPlay': managedTablet},
                  ]
                : [],
            'requests': unlocked ? requests : [],
          };
        case 'familyRead':
          expect(unlocked, isTrue);
          return local.save();
        case 'familyApply':
        case 'familyWrite':
          return null;
        case 'lock':
          unlocked = false;
          return null;
        case 'installChildApp':
        case 'shareApproval':
          responses.add(call);
          return null;
        case 'respond':
          responses.add(call);
          final row = requests.singleWhere(
            (r) => r['channel'] == call.arguments['channel'],
          );
          expect(row['id'], call.arguments['id']);
          if (conflict && responses.length == 1) {
            throw PlatformException(code: 'conflict');
          }
          row['status'] = call.arguments['approve'] == true
              ? 'approved'
              : 'denied';
          return null;
        default:
          fail('Appel inattendu ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(
      MaterialApp(home: FamilyHome(familyTransport: transport)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> expectQueueCleared(WidgetTester tester) async {
    // On a short screen the decision buttons can be a full page below the count.
    final count = find.text('En attente · 0');
    await tester.scrollUntilVisible(
      count,
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(count.hitTestable(), findsOneWidget);
  }

  testWidgets('Installer pour Noé inclut sa tablette partagée avec Lou', (
    tester,
  ) async {
    await start(tester, sharedTablet: true);
    await tap(tester, 'Enfants');
    final install = find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is FamilyChildCard && w.name == 'Noé',
      ),
      matching: find.text('Installer à distance'),
    );
    await tester.scrollUntilVisible(
      install,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(install);
    await tester.pumpAndSettle();
    await tap(tester, 'Installer sur tous ses appareils');
    await tester.enterText(find.byType(TextField).last, 'org.example.agenda');
    await tap(tester, 'Envoyer à tous');
    expect(responses.map((c) => c.method), [
      'installChildApp',
      'installChildApp',
    ]);
    expect(
      responses.map((c) => c.arguments['channel']),
      unorderedEquals(_phones.map((p) => p['channel'])),
    );
    expect(
      responses.map((c) => c.arguments['packageName']),
      everyElement('org.example.agenda'),
    );
  });

  testWidgets('Un parent confirme le rétablissement du quota partagé', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await start(tester, spent: true);
    await tap(tester, 'Enfants');
    final oldRead = timeReads.single;
    const action = 'Réinitialiser le compteur';
    await tester.scrollUntilVisible(
      find.text(action),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('0 min sur 30 min'), findsOneWidget);
    await tap(tester, action);
    expect(find.text('Réinitialiser le compteur de Noé ?'), findsOneWidget);
    expect(find.textContaining('remis à zéro'), findsOneWidget);
    expect(find.textContaining('bonus restants'), findsOneWidget);
    await tap(tester, 'Annuler');
    expect(resets, isEmpty);
    await tap(tester, action);
    await tap(tester, 'Réinitialiser');
    expect(resets.single, {
      'version': local.roster!.version,
      'child': local.roster!.groups.keys.single,
      'renewAt': 1800000000000,
    });
    expect(find.text('30 min sur 30 min'), findsOneWidget);
    expect(find.text('Temps utilisé · 0 min 00 s'), findsOneWidget);
    expect(find.text(action), findsNothing);
    expect(responses, isEmpty);
    // A reply already in flight at confirmation cannot undo the reset.
    oldRead.complete({
      'version': local.roster!.version,
      'revision': 'a' * 64,
      'budgets': {
        local.roster!.groups.keys.single: {
          'minutes': 30,
          'charged': 1800000,
          'renewAt': 1800000000000,
          'running': [],
        },
      },
    });
    await tester.pumpAndSettle();
    expect(find.text('30 min sur 30 min'), findsOneWidget);
    expect(find.text(action), findsNothing);
  });

  testWidgets(
    'Une limite passée à zéro permet d’effacer le temps déjà utilisé',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await start(tester, spent: true);
      await tap(tester, 'Enfants');
      final id = local.roster!.groups.keys.single;
      timeReads.single.complete({
        'version': local.roster!.version,
        'revision': 'a' * 64,
        'budgets': {
          id: {
            'minutes': 0,
            'charged': 90000,
            'renewAt': 1800000000000,
            'running': [],
          },
        },
      });
      await tester.pumpAndSettle();
      const action = 'Réinitialiser le compteur';
      await tester.scrollUntilVisible(
        find.text(action),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Temps utilisé · 1 min 30 s'), findsOneWidget);
      await tap(tester, action);
      expect(find.textContaining('prévoit 0 min'), findsOneWidget);
      await tap(tester, 'Réinitialiser');
      expect(resets.single['child'], id);
      expect(find.text('0 min de temps prévu'), findsOneWidget);
      expect(find.text('Temps utilisé · 0 min 00 s'), findsOneWidget);
      expect(find.text(action), findsNothing);
    },
  );

  for (final managed in [false, true]) {
    testWidgets(
      'Une demande sur le téléphone suffit pour la tablette (gérée = $managed)',
      (tester) async {
        await start(tester, onlyPhone: true, managedTablet: managed);
        expect(
          find.textContaining('Accord aussi pour Tablette'),
          findsOneWidget,
        );
        await tap(tester, 'Autoriser');
        expect(find.textContaining('Téléphone · Tablette'), findsOneWidget);
        expect(
          find.textContaining('appareils ajoutés plus tard'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Sauvegarder sur le serveur familial'),
          findsNothing,
        );
        if (managed) {
          expect(find.textContaining('le relais transmettra'), findsOneWidget);
        }
        expect(responses, isEmpty);
        await tap(tester, 'Autoriser sur 2 appareils');
        expect(responses.map((c) => c.method), ['respond', 'shareApproval']);
        expect(responses.first.arguments.containsKey('archiveKey'), isFalse);
        expect(
          responses.first.arguments.containsKey('archiveReceiver'),
          isFalse,
        );
        expect(responses.last.arguments, {
          'channel': _phones.last['channel'],
          'from': _phones.first['channel'],
          'id': responses.first.arguments['id'],
          'managed': managed,
        });
        await expectQueueCleared(tester);
      },
    );
  }

  testWidgets('Les demandes Managed Google Play ne partagent aucun APK', (
    tester,
  ) async {
    await start(
      tester,
      managedPhone: true,
      managedTablet: true,
      managedRequest: true,
    );
    await tap(tester, 'Autoriser');
    expect(
      find.textContaining('Sauvegarder sur le serveur familial'),
      findsNothing,
    );
    expect(find.textContaining('sur chaque appareil'), findsOneWidget);
    expect(find.textContaining('le relais transmettra'), findsOneWidget);
    await tap(tester, 'Autoriser sur 2 appareils');
    expect(responses.map((c) => c.method), ['respond', 'respond']);
    for (final response in responses) {
      expect(response.arguments.containsKey('archiveKey'), isFalse);
    }
  });

  testWidgets(
    'Une ancienne demande ne propose plus la sauvegarde après inscription',
    (tester) async {
      await start(tester, managedPhone: true);
      await tap(tester, 'Autoriser');
      expect(
        find.textContaining('Sauvegarder sur le serveur familial'),
        findsNothing,
      );
      expect(responses, isEmpty);
    },
  );

  testWidgets('Un refus concerne uniquement la demande réelle', (tester) async {
    await start(tester, onlyPhone: true);
    await tap(tester, 'Refuser');
    await tap(tester, 'Refuser');
    expect(responses.single.method, 'respond');
    expect(responses.single.arguments['approve'], false);
  });

  testWidgets(
    'Un accord en conflit ne déclenche aucune installation sur la tablette',
    (tester) async {
      await start(tester, onlyPhone: true, conflict: true);
      await tap(tester, 'Autoriser');
      await tap(tester, 'Autoriser sur 2 appareils');
      expect(responses.single.method, 'respond');
      expect(find.textContaining('Décision à vérifier pour'), findsOneWidget);
    },
  );

  testWidgets('Un appareil sans demande déplacé entre-temps ne reçoit rien', (
    tester,
  ) async {
    await start(tester, onlyPhone: true);
    await tap(tester, 'Autoriser');
    await tester.runAsync(
      () => api.edit(
        local,
        (r) => r.editGroup(null, 'Lina', {_phones.last['channel']!}),
      ),
    );
    await tap(tester, 'Autoriser sur 2 appareils');
    expect(responses, isEmpty);
    expect(
      find.textContaining('Vérifiez les appareils de cet enfant'),
      findsOneWidget,
    );
  });

  for (final approve in [true, false]) {
    final action = approve ? 'Autoriser' : 'Refuser';
    testWidgets('$action sur deux appareils avec une seule confirmation', (
      tester,
    ) async {
      await start(tester);
      expect(
        find.text('Noé · 2 appareils · Téléphone · Tablette'),
        findsOneWidget,
      );
      await tap(tester, action);
      expect(responses, isEmpty);
      await tap(tester, '$action sur 2 appareils');
      expect(
        responses.map((c) => c.arguments['channel']),
        _phones.map((p) => p['channel']),
      );
      expect(responses.every((c) => c.arguments['approve'] == approve), isTrue);
      expect(responses.first.arguments.containsKey('archiveReceiver'), isFalse);
      expect(
        responses.every(
          (c) =>
              !c.arguments.containsKey('archiveKey') &&
              !c.arguments.containsKey('archiveReceiver'),
        ),
        isTrue,
      );
      await expectQueueCleared(tester);
    });
  }

  testWidgets(
    'Un conflit sur le premier téléphone ne valide pas la demande de la tablette',
    (tester) async {
      await start(tester, conflict: true);
      await tap(tester, 'Autoriser');
      await tap(tester, 'Autoriser sur 2 appareils');
      expect(responses, hasLength(1));
      expect(
        find.text('Décision à vérifier pour Téléphone, Tablette.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('Annule une décision après la réaffectation d’un appareil', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'Autoriser');
    await tester.runAsync(
      () => api.edit(
        local,
        (r) => r.editGroup(null, 'Lina', {_phones.last['channel']!}),
      ),
    );
    await tap(tester, 'Autoriser sur 2 appareils');
    expect(responses, isEmpty);
    expect(
      find.textContaining('Vérifiez les appareils de cet enfant'),
      findsOneWidget,
    );
  });

  testWidgets('Le verrouillage referme le code et masque les membres', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'Téléphones');
    final shortcut = find.text('Code Famille');
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.byType(PairingQrCode), findsOneWidget);
    expect(find.text(local.displayCode), findsOneWidget);
    await _channel.invokeMethod<void>('lock');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);
    expect(find.byType(PairingQrCode), findsNothing);
    expect(find.text(local.displayCode), findsNothing);
    expect(find.textContaining('Noé'), findsNothing);
  });
}
