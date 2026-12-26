import 'dart:async';

import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');

void main() {
  late Map<String, Object> state;
  late List<MethodCall> calls;
  late int remaining;
  late bool authenticated;
  Completer<void>? sync;
  Completer<void>? setting;

  Future<void> start(
    WidgetTester tester, {
    bool locked = false,
    bool online = false,
    bool autoLock = true,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    remaining = autoLock ? 30000 : -1;
    calls = [];
    authenticated = false;
    sync = setting = null;
    state = {
      'configured': true,
      'parent': true,
      'admin': !locked,
      'ios': true,
      'deviceUnlock': locked,
      'deviceUnlockAvailable': true,
      'parentIdleMs': remaining,
      'relay': online,
      'server': 'https://relay.example',
      'children': [
        if (online) {'channel': 'one', 'name': 'Alice', 'platform': 'ios'},
      ],
    };
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'state':
          return state;
        case 'parentRemaining':
          return remaining;
        case 'parentActivity':
          if (remaining > 0) remaining = 30000;
          return remaining;
        case 'lock':
          state['admin'] = false;
        case 'unlockDevice':
          expect(call.arguments, isNull);
          state['admin'] = authenticated;
          return authenticated;
        case 'unlock':
          state['admin'] = true;
        case 'sync':
          await sync?.future;
        case 'setParentAutoLock':
          remaining = call.arguments['enabled'] == true ? 30000 : -1;
          state['parentIdleMs'] = remaining;
        case 'setDeviceUnlock':
          await setting?.future;
          state['deviceUnlock'] = call.arguments['enabled'] as bool;
        default:
          fail('Appel inattendu ${call.method}');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label);
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(target, 240);
    }
    await tester.ensureVisible(target);
    // Let the list lay out the scrolled item above the navigation bar.
    await tester.pump();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  void switchApp(WidgetTester tester) {
    for (final status in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(status);
    }
  }

  testWidgets('Un retour rapide conserve la page sans renouveler la session', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'Réglages');
    final count = calls.where((c) => c.method == 'parentActivity').length;
    expect(count, isPositive);
    remaining = 1250;
    switchApp(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1249));
    expect(find.text('Déverrouillage du téléphone'), findsOneWidget);
    expect(calls.where((c) => c.method == 'parentActivity'), hasLength(count));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Déverrouiller'), findsOneWidget);
    expect(calls.where((c) => c.method == 'lock'), hasLength(1));
  });

  testWidgets(
    'Le mode manuel survit à la pause et le délai peut être réactivé',
    (tester) async {
      await start(tester);
      await tap(tester, 'Réglages');
      const label = 'Verrouillage automatique';
      await tap(tester, label);
      expect(remaining, -1);
      switchApp(tester);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 5));
      expect(find.text(label), findsOneWidget);
      expect(calls.where((c) => c.method == 'lock'), isEmpty);
      await tap(tester, label);
      expect(remaining, 30000);
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.text('Déverrouiller'), findsOneWidget);
      expect(calls.where((c) => c.method == 'lock'), hasLength(1));
    },
  );

  testWidgets(
    'Sans délai, un retour après 30 secondes conserve la page et le cadenas fonctionne',
    (tester) async {
      await start(tester, autoLock: false);
      await tap(tester, 'Réglages');
      switchApp(tester);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 31));
      expect(find.text('Déverrouillage du téléphone'), findsOneWidget);
      expect(calls.where((c) => c.method == 'parentActivity'), isEmpty);
      await tester.tap(find.byTooltip('Verrouiller'));
      await tester.pumpAndSettle();
      expect(find.text('Déverrouiller'), findsOneWidget);
      expect(calls.where((c) => c.method == 'lock'), hasLength(1));
    },
  );

  testWidgets('Un retour après expiration ferme aussi le formulaire ouvert', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'Réglages');
    await tap(tester, 'Changer le mot de passe');
    expect(find.byType(AlertDialog), findsOneWidget);
    remaining = 0;
    switchApp(tester);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Déverrouiller'), findsOneWidget);
  });

  testWidgets('La saisie dans une fenêtre renouvelle les 30 secondes', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'Réglages');
    await tap(tester, 'Changer le mot de passe');
    final field = find.byType(TextField).first;
    await tester.showKeyboard(field);
    await tester.pump(const Duration(seconds: 24));
    final count = calls.where((c) => c.method == 'parentActivity').length;
    tester.testTextInput.enterText('saisie');
    await tester.pump();
    expect(
      calls.where((c) => c.method == 'parentActivity').length,
      greaterThan(count),
    );
    await tester.pump(const Duration(milliseconds: 29999));
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Déverrouiller'), findsOneWidget);
  });

  testWidgets('Seul le système peut valider le déverrouillage du téléphone', (
    tester,
  ) async {
    await start(tester, locked: true);
    await tap(tester, 'Déverrouiller avec le téléphone');
    expect(find.text('Déverrouiller'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Réglages'), findsNothing);
    authenticated = true;
    await tap(tester, 'Déverrouiller avec le téléphone');
    expect(find.text('Réglages'), findsOneWidget);
    expect(calls.where((c) => c.method == 'unlock'), isEmpty);
    await tap(tester, 'Réglages');
    await tap(tester, 'Déverrouillage du téléphone');
    await tester.tap(find.byTooltip('Verrouiller'));
    await tester.pumpAndSettle();
    expect(find.text('Déverrouiller avec le téléphone'), findsNothing);
    expect(find.text('Déverrouiller'), findsOneWidget);
  });

  testWidgets(
    'Synchroniser laisse les onglets actifs et les contrôles à la même position',
    (tester) async {
      await start(tester, online: true);
      sync = Completer<void>();
      final button = find.text('Synchroniser maintenant');
      final before = tester.getRect(button);
      await tester.tap(button);
      await tester.pump();
      expect(tester.getRect(button), before);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tap(tester, 'Réglages');
      final toggle = find.text('Déverrouillage du téléphone');
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      expect(toggle, findsOneWidget);
      final position = tester.getRect(toggle);
      sync!.complete();
      await tester.pumpAndSettle();
      expect(tester.getRect(toggle), position);
      setting = Completer<void>();
      await tester.tap(toggle);
      await tester.pump();
      expect(tester.getRect(toggle), position);
      setting!.complete();
      await tester.pumpAndSettle();
      expect(tester.getRect(toggle), position);
    },
  );
}
