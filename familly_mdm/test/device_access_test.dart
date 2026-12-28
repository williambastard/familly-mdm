import 'dart:async';

import 'package:familly_mdm/device_access.dart';
import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');

void main() {
  late List<MethodCall> commands;
  late List<Map<String, Object>> devices;

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> start(
    WidgetTester tester, {
    bool iphone = false,
    bool relay = true,
    int count = 3,
    Future<bool>? signal,
  }) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    commands = [];
    devices = [
      for (var i = 0; i < count; i++)
        {'name': 'Téléphone $i', 'channel': 'device-$i'},
    ];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'state') {
        return {
          'configured': true,
          'admin': true,
          'parent': true,
          'ios': iphone,
          'children': devices,
          'relay': relay,
          if (signal != null) 'syncSeconds': 5,
        };
      }
      if (call.method == 'subscribe' && signal != null) {
        final response = signal;
        signal = Completer<bool>().future;
        return response;
      }
      if (call.method == 'sync') {
        commands.add(call);
        return null;
      }
      if (call.method == 'setChildAccess') {
        commands.add(call);
        for (final device in devices) {
          if (call.arguments['channels'].contains(device['channel'])) {
            device['accessBlocked'] = call.arguments['blocked'];
            device['accessPending'] = true;
          }
        }
        return null;
      }
      fail('Appel inattendu ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
    expect(find.byType(PhoneAccessButton), findsNothing);
    expect(find.text('Bloquer l’accès'), findsNothing);
    await tap(tester, 'Téléphones');
  }

  testWidgets(
    'Un seul enfant sur iPhone, deux commandes directes sans attendre son retour',
    (tester) async {
      await start(tester, count: 1, iphone: true);
      await tap(tester, 'Bloquer le téléphone');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Blocage en cours'), findsOneWidget);
      expect(
        find.textContaining('Blocage automatique dès réception'),
        findsOneWidget,
      );
      expect(commands.single.arguments, {
        'channels': ['device-0'],
        'blocked': true,
      });
      await tap(tester, 'Débloquer le téléphone');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Déblocage en cours'), findsOneWidget);
      expect(commands.map((c) => c.method), [
        'setChildAccess',
        'setChildAccess',
      ]);
      expect(commands.last.arguments, {
        'channels': ['device-0'],
        'blocked': false,
      });
    },
  );

  testWidgets(
    'La fiche envoie la commande au seul téléphone choisi, sans ses réglages',
    (tester) async {
      await start(tester, iphone: true, count: 2);
      final target = find.byKey(const ValueKey('device-1'));
      await tester.scrollUntilVisible(
        target,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      for (final blocked in [true, false]) {
        final button = find.descendant(
          of: target,
          matching: find.text(
            blocked ? 'Bloquer le téléphone' : 'Débloquer le téléphone',
          ),
        );
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(commands.last.arguments, {
          'channels': ['device-1'],
          'blocked': blocked,
        });
      }
      expect(commands.map((c) => c.method), [
        'setChildAccess',
        'setChildAccess',
      ]);
      expect(devices.first['accessBlocked'], isNull);
    },
  );

  testWidgets('Choisir plusieurs appareils et en rétablir un seul sur iPhone', (
    tester,
  ) async {
    await start(tester, iphone: true);
    await tap(tester, 'Bloquer l’accès');
    final confirm = find.widgetWithText(FilledButton, 'Bloquer');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tap(tester, 'Téléphone 1');
    await tap(tester, 'Téléphone 1');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tap(tester, 'Téléphone 0');
    await tap(tester, 'Téléphone 2');
    expect(commands, isEmpty);
    await tap(tester, 'Bloquer');
    expect(commands.single.arguments, {
      'channels': ['device-0', 'device-2'],
      'blocked': true,
    });
    await tap(tester, 'Rétablir l’accès');
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Blocage en cours')),
      findsNWidgets(2),
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Téléphone 1')),
      findsNothing,
    );
    await tap(tester, 'Téléphone 2');
    await tap(tester, 'Rétablir');
    expect(commands.last.arguments, {
      'channels': ['device-2'],
      'blocked': false,
    });
    expect(devices[0]['accessBlocked'], isTrue);
    expect(devices[1]['accessBlocked'], isNull);
  });

  testWidgets('Android permet de choisir le dernier appareil de la liste', (
    tester,
  ) async {
    await start(tester, count: 10);
    await tap(tester, 'Bloquer l’accès');
    await tap(tester, 'Téléphone 9');
    await tap(tester, 'Bloquer');
    expect(commands.single.arguments, {
      'channels': ['device-9'],
      'blocked': true,
    });
  });

  testWidgets('La synchronisation attend la fin de la sélection groupée', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final signal = Completer<bool>();
    await start(tester, count: 2, signal: signal.future);
    await tap(tester, 'Bloquer l’accès');
    await tap(tester, 'Téléphone 0');
    signal.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(commands, isEmpty);
    await tap(tester, 'Bloquer');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(commands.map((c) => c.method), ['setChildAccess', 'sync']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Un changement d’application ne valide aucune commande', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'Bloquer l’accès');
    await tap(tester, 'Téléphone 0');
    await tap(tester, 'Annuler');
    await tap(tester, 'Bloquer l’accès');
    await tap(tester, 'Téléphone 1');
    // A quick switch preserves the confirmation and still requires a choice.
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
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(commands, isEmpty);
    await tap(tester, 'Annuler');
    expect(find.byType(AlertDialog), findsNothing);
    expect(commands, isEmpty);
  });

  testWidgets('Le relais familial est requis pour envoyer la commande', (
    tester,
  ) async {
    await start(tester, relay: false);
    await tap(tester, 'Bloquer l’accès');
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining('Configurez le relais familial'),
      ),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(commands, isEmpty);
  });
}
