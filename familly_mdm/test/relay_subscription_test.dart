import 'dart:async';

import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _control = MethodChannel('org.familly.mdm/control');

void main() {
  late Map<String, Object> state;
  late List<MethodCall> calls;
  late Map<String, Completer<bool?>> reads;
  late Completer<void>? syncing;

  Future<void> start(
    WidgetTester tester, {
    bool parent = true,
    bool iphoneChild = false,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(440, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    state = {
      'configured': true,
      'admin': !iphoneChild,
      'parent': parent,
      'ios': parent || iphoneChild,
      'owner': !parent && !iphoneChild,
      'linked': !parent,
      'relay': true,
      'syncSeconds': 5,
      'server': 'https://relay.example',
      'children': [
        {'channel': 'alpha', 'name': 'Alice'},
        {'channel': 'beta', 'name': 'Bob'},
      ],
    };
    calls = [];
    reads = {};
    syncing = null;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_control, (call) async {
      if (call.method == 'state') return state;
      calls.add(call);
      switch (call.method) {
        case 'subscribe':
          final id = call.arguments['channel'] as String;
          expect(reads[id]?.isCompleted, isNot(false));
          return (reads[id] = Completer<bool?>()).future;
        case 'sync':
          await syncing?.future;
        case 'lock':
          state['admin'] = false;
        case 'setSyncSeconds':
          state['syncSeconds'] = call.arguments['seconds'] as int;
        default:
          fail('Appel inattendu ${call.method}');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_control, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('Un abonnement par enfant, aucune synchronisation à vide', (
    tester,
  ) async {
    await start(tester);
    expect(reads.keys, unorderedEquals(['alpha', 'beta']));
    reads['alpha']!.complete(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(calls.map((call) => call.method), everyElement('subscribe'));
    expect(calls.length, 3);
    reads['beta']!.complete(true);
    await tester.pump();
    expect(calls.last.method, 'sync');
    expect(calls.last.arguments, {'channel': 'beta'});
  });

  testWidgets(
    'L’iPhone enfant écoute seulement ses réponses hors session parent',
    (tester) async {
      await start(tester, parent: false, iphoneChild: true);
      expect(reads.keys, ['local']);
      expect(find.text('Espace parent'), findsOneWidget);
      reads['local']!.complete(true);
      await tester.pump();
      expect(calls.last.method, 'sync');
      expect(calls.last.arguments, {'channel': 'local'});
      expect(find.text('Espace parent'), findsOneWidget);
    },
  );

  testWidgets(
    'Deux signaux simultanés sont traités sans opérations concurrentes',
    (tester) async {
      await start(tester);
      syncing = Completer<void>();
      reads['alpha']!.complete(true);
      reads['beta']!.complete(true);
      await tester.pump();
      final syncs = calls.where((call) => call.method == 'sync');
      expect(syncs.length, 1);
      syncing!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(syncs.map((call) => call.arguments['channel']), ['alpha', 'beta']);
    },
  );

  testWidgets('Le verrouillage ignore les réponses tardives', (tester) async {
    await start(tester);
    await tap(tester, 'Réglages');
    await tester.tap(find.byTooltip('Verrouiller'));
    await tester.pumpAndSettle();
    reads['alpha']!.complete(true);
    reads['beta']!.complete(true);
    await tester.pump(const Duration(seconds: 10));
    expect(calls.map((call) => call.method), [
      'subscribe',
      'subscribe',
      'lock',
    ]);
  });

  testWidgets('Deux lectures de secours sont traitées puis espacées', (
    tester,
  ) async {
    await start(tester);
    reads['alpha']!.complete(null);
    reads['beta']!.completeError(PlatformException(code: 'offline'));
    await tester.pump();
    expect(calls.where((call) => call.method == 'sync').length, 1);
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      calls.where((c) => c.method == 'sync').map((c) => c.arguments['channel']),
      ['alpha', 'beta'],
    );
    await tester.pump(const Duration(seconds: 4));
    expect(calls.length, 4);
    await tester.pump(const Duration(seconds: 1));
    expect(calls.where((call) => call.method == 'subscribe').length, 4);
  });

  testWidgets('Une erreur du suivi en direct déclenche une lecture immédiate', (
    tester,
  ) async {
    await start(tester);
    state['requests'] = [
      {
        'id': 'r1',
        'channel': 'alpha',
        'child': 'Alice',
        'status': 'pending',
        'label': 'Dessin',
        'packageName': 'org.example.dessin',
        'createdAt': 1800000000000,
        'size': 20,
        'version': '1',
      },
    ];
    reads['alpha']!.completeError(PlatformException(code: 'timeout'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'sync');
    expect(calls.last.arguments, {'channel': 'alpha'});
    expect(find.text('Dessin'), findsOneWidget);
    expect(find.text('Aucune demande en attente.'), findsNothing);
  });

  testWidgets('La liste apparaît avant la fin des envois du parent', (
    tester,
  ) async {
    await start(tester);
    syncing = Completer<void>();
    reads['alpha']!.complete(true);
    await tester.pump();
    expect(calls.last.method, 'sync');
    state['requests'] = [
      {
        'id': 'r2',
        'channel': 'alpha',
        'child': 'Alice',
        'status': 'pending',
        'source': 'play',
        'packageName': 'org.example.dessin',
        'createdAt': 1800000000000,
      },
    ];
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _control.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('requestsChanged'),
      ),
      (_) {},
    );
    await tester.pump();
    expect(find.text('Demande Google Play'), findsOneWidget);
    expect(syncing!.isCompleted, isFalse);
    syncing!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Demande Google Play'), findsOneWidget);
    expect(calls.where((call) => call.method == 'sync').length, 1);
  });

  testWidgets('Revenir aux demandes actualise tous les téléphones', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'Téléphones');
    await tap(tester, 'Demandes');
    expect(calls.last.method, 'sync');
    expect(calls.last.arguments, isNull);
    await tap(tester, 'Synchroniser maintenant');
    expect(calls.last.method, 'sync');
    expect(calls.last.arguments, {'refreshRequests': true});
  });

  testWidgets('Le parent choisit la fréquence sur le téléphone géré', (
    tester,
  ) async {
    await start(tester, parent: false);
    await tap(tester, 'Réglages');
    await tap(tester, 'Vérification du relais');
    await tap(tester, 'Toutes les 10 secondes');
    expect(calls.single.method, 'setSyncSeconds');
    expect(calls.single.arguments, {'seconds': 10});
    expect(
      find.text('Toutes les 10 secondes sur ce téléphone'),
      findsOneWidget,
    );
  });
}
