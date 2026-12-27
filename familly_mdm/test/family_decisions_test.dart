import 'dart:convert';

import 'package:crypto/crypto.dart';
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
  Future<FamilyJson> transport(Uri uri, String auth, FamilyJson? body) async {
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
    bool managedTablet = false,
    bool managedPhone = false,
    bool managedRequest = false,
    bool aptoide = false,
  }) async {
    responses = [];
    api = FamilyApi(
      defaultFamilyServer,
      FamilyApi.generateCode(),
      transport: transport,
    );
    local = (await tester.runAsync(() async {
      final account = await api.create('Parent', _phones);
      return api.edit(
        account,
        (r) => r.editGroup(null, 'Noé', r.devices.keys.toSet()),
      );
    }))!;
    final requests = [
      for (final (index, phone) in _phones.take(onlyPhone ? 1 : 2).indexed)
        <String, Object?>{
          'channel': phone['channel'],
          'child': phone['name'],
          'id': '12345678-1000-4321-8000-01234567890$index',
          'label': 'Agenda',
          if (!aptoide) 'source': 'play',
          if (aptoide) 'apkOrigin': 'aptoide',
          if (managedRequest) 'delivery': 'managed-play',
          'packageName': 'org.example.agenda',
          'sha256': sha256
              .convert(utf8.encode('play:org.example.agenda'))
              .toString(),
          'size': aptoide ? 10000 : 0,
          'signerSha256': aptoide ? '1' * 64 : '',
          'version': aptoide ? '2.3' : '',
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

  testWidgets(
    'Un seul accord Aptoide installe sur le téléphone et réplique la sauvegarde',
    (tester) async {
      await start(tester, onlyPhone: true, aptoide: true);
      await tap(tester, 'Autoriser');
      expect(
        find.textContaining('Aptoide a fourni ce fichier'),
        findsOneWidget,
      );
      expect(find.textContaining('Téléphone · Tablette'), findsOneWidget);
      expect(
        find.textContaining('tous les Android de la famille'),
        findsNothing,
      );
      await tap(tester, 'Autoriser sur 2 appareils');
      expect(responses.map((c) => c.method), ['respond', 'shareApproval']);
      expect(responses.first.arguments['approve'], true);
      expect(
        responses.first.arguments['archiveKey'],
        matches(RegExp(r'^[0-9a-f]{64}$')),
      );
      expect(
        responses.last.arguments['archiveKey'],
        responses.first.arguments['archiveKey'],
      );
      expect(responses.last.arguments['channel'], _phones.last['channel']);
    },
  );

  testWidgets('Aptoide exclut une tablette inscrite à Managed Google Play', (
    tester,
  ) async {
    await start(tester, onlyPhone: true, aptoide: true, managedTablet: true);
    await tap(tester, 'Autoriser');
    expect(find.textContaining('Téléphone · Tablette'), findsNothing);
    await tap(tester, 'Autoriser');
    expect(responses.single.method, 'respond');
    expect(responses.single.arguments['channel'], _phones.first['channel']);
    expect(responses.single.arguments['archiveKey'], isNotNull);
  });

  testWidgets('Refuser Aptoide ne crée aucune sauvegarde', (tester) async {
    await start(tester, onlyPhone: true, aptoide: true);
    await tap(tester, 'Refuser');
    await tap(tester, 'Refuser');
    expect(responses.single.method, 'respond');
    expect(responses.single.arguments['approve'], false);
    expect(responses.single.arguments.containsKey('archiveKey'), false);
  });

  testWidgets('Un accord Aptoide en conflit ne se propage pas', (tester) async {
    await start(tester, onlyPhone: true, aptoide: true, conflict: true);
    await tap(tester, 'Autoriser');
    await tap(tester, 'Autoriser sur 2 appareils');
    expect(responses.single.method, 'respond');
    expect(find.textContaining('Décision à vérifier pour'), findsOneWidget);
  });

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
          find.textContaining('Sauvegarder sur le serveur familial'),
          managed ? findsNothing : findsOneWidget,
        );
        if (managed) {
          expect(
            find.textContaining('Sur les autres appareils'),
            findsOneWidget,
          );
        }
        expect(responses, isEmpty);
        await tap(tester, 'Autoriser sur 2 appareils');
        expect(responses.map((c) => c.method), ['respond', 'shareApproval']);
        final key = responses.first.arguments['archiveKey'];
        if (!managed) {
          expect(key, matches(RegExp(r'^[0-9a-f]{64}$')));
        } else {
          expect(key, isNull);
        }
        expect(
          responses.first.arguments.containsKey('archiveReceiver'),
          isFalse,
        );
        expect(responses.last.arguments, {
          'channel': _phones.last['channel'],
          'from': _phones.first['channel'],
          'id': responses.first.arguments['id'],
          'managed': managed,
          if (!managed) 'archiveKey': key,
        });
        await expectQueueCleared(tester);
      },
    );
  }

  testWidgets('Le parent peut refuser la copie tout en autorisant la fiche', (
    tester,
  ) async {
    await start(tester, onlyPhone: true);
    await tap(tester, 'Autoriser');
    expect(
      find.textContaining('autres Android compatibles de cet enfant'),
      findsOneWidget,
    );
    await tap(tester, 'Sauvegarder sur le serveur familial');
    await tap(tester, 'Autoriser sur 2 appareils');
    expect(responses, hasLength(2));
    expect(
      responses.every((c) => !c.arguments.containsKey('archiveKey')),
      isTrue,
    );
  });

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
    expect(find.textContaining('Aucun APK'), findsOneWidget);
    expect(find.textContaining('Sur les autres appareils'), findsNothing);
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
    expect(find.textContaining('Vérifiez la composition'), findsOneWidget);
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
      if (approve) {
        expect(responses.last.arguments['archiveReceiver'], isTrue);
        expect(responses.first.arguments['archiveKey'], isNotNull);
        expect(
          responses.last.arguments['archiveKey'],
          responses.first.arguments['archiveKey'],
        );
      } else {
        expect(
          responses.every((c) => !c.arguments.containsKey('archiveKey')),
          isTrue,
        );
      }
      await expectQueueCleared(tester);
    });
  }

  testWidgets(
    'Un conflit sur le premier téléphone ne livre pas une copie à la tablette',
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
    expect(find.textContaining('Vérifiez la composition'), findsOneWidget);
  });

  testWidgets('Le verrouillage referme le code et masque les membres', (
    tester,
  ) async {
    await start(tester);
    final shortcut = find.byTooltip('Afficher le QR code Famille');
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
