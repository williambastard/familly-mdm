import 'package:familly_mdm/factory_reset.dart';
import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _password = 'mot de passe du parent';

void main() {
  late List<MethodCall> calls;
  final tile = find.byType(FactoryResetTile);
  final confirm = find.widgetWithText(FilledButton, 'Tout effacer');

  Future<void> start(
    WidgetTester tester, {
    bool parent = false,
    bool ios = false,
    bool admin = true,
    bool owner = true,
    bool allowed = true,
    bool canRequestPermission = false,
    bool grantPermission = false,
    bool relay = true,
  }) async {
    calls = [];
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'state') {
        return {
          'configured': true,
          'admin': admin,
          'parent': parent,
          'owner': !parent && owner,
          'canFactoryReset': allowed,
          'canRequestResetPermission': canRequestPermission,
          'relay': relay,
          'server': 'https://relay.example',
          'ios': ios,
          'children': [
            if (parent)
              for (final (id, name) in [('one', 'Alice'), ('two', 'Basile')])
                {
                  'channel': id,
                  'name': name,
                  'platform': 'android',
                  'canFactoryReset': allowed,
                },
          ],
        };
      }
      if (call.method == 'lock') {
        admin = false;
        return null;
      }
      calls.add(call);
      if (call.method == 'requestResetPermission') {
        allowed = grantPermission;
        canRequestPermission = !allowed;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
    if (admin) {
      await tester.tap(find.text(parent ? 'Téléphones' : 'Réglages'));
      await tester.pumpAndSettle();
    }
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, {bool remote = false}) async {
    final target = remote ? find.byKey(const ValueKey(('reset', 'two'))) : tile;
    await tester.scrollUntilVisible(
      target,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, target);
  }

  Future<void> fill(WidgetTester tester) async {
    final fields = find.byType(TextField);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    expect(tester.widget<TextField>(fields.first).obscureText, isTrue);
    await tester.enterText(fields.first, _password);
    await tester.enterText(fields.last, 'effacer');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(fields.last, 'EFFACER');
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
  }

  testWidgets('Sur l’appareil géré, annuler puis confirmer sans relais', (
    tester,
  ) async {
    await start(tester, relay: false);
    await open(tester);
    expect(find.text('Réinitialiser ce téléphone ?'), findsOneWidget);
    await fill(tester);
    await tap(tester, find.text('Annuler'));
    expect(calls, isEmpty);
    await open(tester);
    await fill(tester);
    await tap(tester, confirm);
    expect(calls.single.method, 'factoryReset');
    expect(calls.single.arguments, {
      'password': _password,
      'confirmation': 'EFFACER',
    });
  });

  for (final ios in [true, false]) {
    testWidgets('Un seul Android choisi depuis ${ios ? 'iOS' : 'Android'}', (
      tester,
    ) async {
      await start(tester, parent: true, ios: ios);
      await open(tester, remote: true);
      expect(find.text('Réinitialiser « Basile » ?'), findsOneWidget);
      expect(find.textContaining('5 minutes'), findsOneWidget);
      await fill(tester);
      await tap(tester, confirm);
      expect(calls.single.method, 'factoryResetChild');
      expect(calls.single.arguments, {
        'name': 'Basile',
        'channel': 'two',
        'password': _password,
        'confirmation': 'EFFACER',
      });
      expect(
        find.textContaining('L’effacement n’est pas confirmé'),
        findsOneWidget,
      );
    });
  }

  testWidgets('Une session expirée ferme la confirmation', (tester) async {
    await start(tester, parent: true);
    await open(tester, remote: true);
    await fill(tester);
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(confirm, findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('Sans relais la commande distante reste indisponible', (
    tester,
  ) async {
    await start(tester, parent: true, relay: false);
    await open(tester, remote: true);
    expect(confirm, findsNothing);
    expect(
      find.text('Configurez le relais familial sur les deux appareils.'),
      findsOneWidget,
    );
    expect(calls, isEmpty);
  });

  for (final granted in [false, true]) {
    testWidgets('Demande Android sans effacement, accord = $granted', (
      tester,
    ) async {
      await start(
        tester,
        allowed: false,
        canRequestPermission: true,
        grantPermission: granted,
      );
      await open(tester);
      expect(find.byType(FactoryResetDialog), findsNothing);
      expect(calls.single.method, 'requestResetPermission');
      expect(calls.single.arguments, isNull);
      expect(
        find.text(
          granted
              ? 'Réinitialiser le téléphone'
              : 'Autoriser la réinitialisation',
        ),
        findsOneWidget,
      );
      if (granted) {
        await open(tester);
        expect(find.byType(FactoryResetDialog), findsOneWidget);
        expect(calls, hasLength(1));
      }
    });
  }

  testWidgets('Profil non compatible, aucune demande ni confirmation locale', (
    tester,
  ) async {
    await start(tester, allowed: false);
    await open(tester);
    expect(confirm, findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('Le parent distant ne peut pas accorder le droit Android', (
    tester,
  ) async {
    await start(
      tester,
      parent: true,
      allowed: false,
      canRequestPermission: true,
    );
    await tester.scrollUntilVisible(
      find.text('Basile'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tile, findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('L’enfant ne voit pas la réinitialisation', (tester) async {
    await start(tester, admin: false);
    expect(tile, findsNothing);
    expect(find.text('Réglages'), findsNothing);
  });

  testWidgets('Mode limité sans commande de réinitialisation', (tester) async {
    await start(tester, owner: false);
    await tester.scrollUntilVisible(
      find.text('Effacer l’historique'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tile, findsNothing);
  });
}
