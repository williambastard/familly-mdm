import 'package:familly_mdm/kid_art.dart';
import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');

void main() {
  final actions = <String>[];

  Future<void> start(
    WidgetTester tester, {
    bool ios = false,
    bool paused = false,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    actions.clear();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method != 'state') {
        actions.add(call.method);
        return null;
      }
      return {
        'configured': true,
        'admin': false,
        'parent': false,
        'ios': ios,
        'owner': !ios,
        'guarded': !ios,
        'linked': true,
        'relay': true,
        'childNotifications': true,
        'childNotices': [
          {
            'id': 'first',
            'text': 'On se retrouve à la sortie de l’école !',
            'kind': 'message',
            'issued': 1800000000000,
            'read': true,
          },
        ],
        if (!ios)
          'time': {
            'minutes': 120,
            'remaining': paused ? 0 : 7200000,
            'renewAt': 1800000000000,
            'earned': 600000,
            'locked': paused,
            'numbers': <String>[],
            'successes': 0,
            'filter': false,
          },
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
    expect(find.byType(FoxMascot), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  Future<void> tapCard(WidgetTester tester, String label) async {
    final target = find.text(label);
    await tester.scrollUntilVisible(
      target,
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(target.hitTestable(), findsOneWidget);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'Android compact, les actions restent accessibles en gros texte',
    (tester) async {
      await start(tester);
      await tester.scrollUntilVisible(
        find.text('Demander sur Google Play'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text('Demander sur Google Play').hitTestable(),
        findsOneWidget,
      );
      expect(find.textContaining('APK'), findsNothing);
      await tapCard(tester, 'Partager mon écran');
      expect(find.text('Partager mon écran ?'), findsOneWidget);
      expect(actions, isEmpty);
    },
  );

  testWidgets('iPhone compact, historique puis accès protégé du parent', (
    tester,
  ) async {
    await start(tester, ios: true);
    await tapCard(tester, 'Mes notifications');
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Espace parent'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(FoxMascot), findsNothing);
    expect(tester.takeException(), isNull);
    expect(actions, isEmpty);
  });

  testWidgets('En pause, le bouton d’urgence reste utilisable en gros texte', (
    tester,
  ) async {
    await start(tester, paused: true);
    await tapCard(tester, 'Appel d’urgence');
    expect(actions, ['emergency']);
    expect(find.text('Demander sur Google Play'), findsNothing);
  });
}
