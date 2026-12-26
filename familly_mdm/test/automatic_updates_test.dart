import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _title = 'Mises à jour automatiques';

void main() {
  late List<MethodCall> calls;

  Future<void> start(
    WidgetTester tester, {
    bool parent = false,
    bool ios = false,
    bool admin = true,
    bool relay = true,
  }) async {
    calls = [];
    tester.view.physicalSize = const Size(440, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final child = <String, Object>{'channel': 'alice', 'name': 'Alice'};
    final state = <String, Object>{
      'admin': admin,
      'configured': true,
      'owner': !parent,
      'guarded': !parent,
      'parent': parent,
      'parentOnly': ios,
      'relay': relay,
      'server': 'https://example.org',
      'children': [
        child,
        {'channel': 'bob', 'name': 'Bob', 'autoUpdates': false},
      ],
    };
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'state') return state;
      calls.add(call);
      if (call.method == 'setChildUpdates') {
        child['autoUpdates'] = call.arguments['allowed'];
        child['autoUpdatesPending'] = true;
      } else if (call.method == 'autoUpdates') {
        state['autoUpdates'] = call.arguments['allowed'];
      } else {
        fail('Commande inattendue ${call.method}');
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

  final tiles = find.widgetWithText(SwitchListTile, _title);
  Future<void> toggle(WidgetTester tester) async {
    await tester.ensureVisible(tiles.first);
    await tester.pumpAndSettle();
    await tester.tap(tiles.first);
    await tester.pumpAndSettle();
  }

  for (final ios in [false, true]) {
    testWidgets(
      'Choix indépendant par enfant sur ${ios ? 'iPhone' : 'Android'}',
      (tester) async {
        await start(tester, parent: true, ios: ios);
        expect(tester.widget<SwitchListTile>(tiles.first).value, isTrue);
        expect(tester.widget<SwitchListTile>(tiles.last).value, isFalse);
        expect(find.textContaining('applications Google'), findsNWidgets(2));
        await toggle(tester);
        expect(calls.single.method, 'setChildUpdates');
        expect(calls.single.arguments, {'channel': 'alice', 'allowed': false});
        expect(
          find.textContaining('En attente de confirmation du téléphone.'),
          findsOneWidget,
        );
        await toggle(tester);
        expect(calls.last.arguments, {'channel': 'alice', 'allowed': true});
        expect(tester.widget<SwitchListTile>(tiles.last).value, isFalse);
      },
    );
  }

  testWidgets('Enfant sans accès au réglage', (tester) async {
    await start(tester, admin: false);
    expect(tiles, findsNothing);
  });

  testWidgets('Réglage local actif par défaut, sans relais', (tester) async {
    await start(tester, relay: false);
    expect(tester.widget<SwitchListTile>(tiles).value, isTrue);
    await toggle(tester);
    expect(calls.single.method, 'autoUpdates');
    expect(calls.single.arguments, {'allowed': false});
    expect(tester.widget<SwitchListTile>(tiles).value, isFalse);
  });

  testWidgets('Le réglage distant exige un relais', (tester) async {
    await start(tester, parent: true, relay: false);
    expect(tester.widget<SwitchListTile>(tiles.first).onChanged, isNull);
  });
}
