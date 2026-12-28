import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _phone = {
  'channel': 'device-1',
  'name': 'Téléphone de Joséphine',
  'platform': 'android',
};

void main() {
  final calls = <MethodCall>[];

  Future<void> start(WidgetTester tester, {bool pending = false}) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    calls.clear();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method != 'state') {
        calls.add(call);
        return null;
      }
      return {
        'configured': true,
        'admin': true,
        'parent': true,
        'relay': true,
        'server': 'https://relay.example.org',
        'children': [_phone],
        'requests': [
          if (pending)
            {
              'channel': _phone['channel'],
              'child': _phone['name'],
              'id': '51edb3c9-6785-4c6c-8136-de6cae83881b',
              'source': 'play',
              'label': 'Dessin et coloriage',
              'packageName': 'org.example.dessin.coloriage',
              'version': '2.1',
              'createdAt': 1800000000000,
              'size': 1048576,
              'status': 'pending',
            },
        ],
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).hitTestable();
    expect(target, findsOneWidget);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'Sur écran étroit, le parent peut relire puis annuler sa décision',
    (tester) async {
      await start(tester, pending: true);
      await tester.scrollUntilVisible(
        find.text('Refuser'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Autoriser')).dy,
        greaterThan(tester.getBottomLeft(find.text('Refuser')).dy),
      );
      await tap(tester, 'Refuser');
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('Dessin et coloriage'),
        ),
        findsOneWidget,
      );
      await tap(tester, 'Annuler');
      expect(find.text('Autoriser'), findsOneWidget);
      expect(calls, isEmpty);
    },
  );

  testWidgets('Le bouton d’envoi reste accessible au-dessus du clavier', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'Envoyer un message');
    final field = find.byType(TextField);
    await tester.ensureVisible(field);
    const text = 'Je suis devant la bibliothèque. À tout de suite !';
    await tester.enterText(field, text);
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
    final send = find.widgetWithText(FilledButton, 'Envoyer');
    final keyboardTop =
        tester.view.physicalSize.height - tester.view.viewInsets.bottom;
    expect(tester.getBottomLeft(send).dy, lessThanOrEqualTo(keyboardTop));
    await tap(tester, 'Envoyer');
    expect(calls.single.method, 'sendChildMessage');
    expect(calls.single.arguments, {
      'channel': _phone['channel'],
      'text': text,
    });
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('Les onglets parent restent utilisables en gros texte', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'Téléphones');
    expect(find.text(_phone['name']!), findsOneWidget);
    await tap(tester, 'Séries');
    expect(find.text(_phone['name']!), findsOneWidget);
    expect(find.text('Temps d’écran'), findsNothing);
    await tap(tester, 'Réglages');
    expect(find.text('Relais familial'), findsOneWidget);
    await tap(tester, 'Demandes');
    expect(find.text('Envoyer un message').hitTestable(), findsOneWidget);
  });
}
