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

  Future<void> start(WidgetTester tester, {bool parent = true}) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(440, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    state = {
      'configured': true,
      'admin': true,
      'parent': parent,
      'parentOnly': parent,
      'owner': !parent,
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
    await tap(tester, 'Verrouiller');
    reads['alpha']!.complete(true);
    reads['beta']!.complete(true);
    await tester.pump(const Duration(seconds: 10));
    expect(calls.map((call) => call.method), [
      'subscribe',
      'subscribe',
      'lock',
    ]);
  });

  testWidgets('Ancien relais et erreur réseau respectent le délai de reprise', (
    tester,
  ) async {
    await start(tester);
    reads['alpha']!.complete(null);
    reads['beta']!.completeError(PlatformException(code: 'offline'));
    await tester.pump();
    expect(calls.where((call) => call.method == 'sync').length, 1);
    await tester.pump(const Duration(seconds: 4));
    expect(calls.length, 3);
    await tester.pump(const Duration(seconds: 1));
    expect(calls.where((call) => call.method == 'subscribe').length, 4);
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
