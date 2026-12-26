import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');

void main() {
  late List<MethodCall> commands;
  late List<Map<String, Object>> devices;

  Future<void> start(
    WidgetTester tester, {
    bool iphone = false,
    bool relay = true,
    int count = 3,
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
          'parentOnly': iphone,
          'children': devices,
          'relay': relay,
        };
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
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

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
    expect(find.text('Blocage en attente'), findsNWidgets(2));
    expect(find.text('Téléphone 1'), findsNothing);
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
    await tap(tester, 'Téléphones');
    await tap(tester, 'Bloquer l’accès');
    await tap(tester, 'Téléphone 9');
    await tap(tester, 'Bloquer');
    expect(commands.single.arguments, {
      'channels': ['device-9'],
      'blocked': true,
    });
  });

  testWidgets('Annuler ou quitter la session ne transmet aucune commande', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'Bloquer l’accès');
    await tap(tester, 'Téléphone 0');
    await tap(tester, 'Annuler');
    await tap(tester, 'Bloquer l’accès');
    await tap(tester, 'Téléphone 1');
    // Hidden apps do not render the dialog's dismissal until frames resume.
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
    expect(find.byType(AlertDialog), findsNothing);
    expect(commands, isEmpty);
  });

  testWidgets('Le relais familial est requis pour envoyer la commande', (
    tester,
  ) async {
    await start(tester, relay: false);
    await tap(tester, 'Bloquer l’accès');
    expect(
      find.textContaining('Configurez le relais familial'),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(commands, isEmpty);
  });
}
