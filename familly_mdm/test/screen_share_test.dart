import 'package:familly_mdm/main.dart';
import 'package:familly_mdm/screen_share.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  late List<MethodCall> calls;
  late Map<String, Object> state;
  bool grant = true;

  Future<void> open(WidgetTester tester, {bool parent = false}) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    calls = [];
    grant = true;
    state = {
      'configured': true,
      'parent': parent,
      'admin': parent,
      'linked': !parent,
      'relay': true,
      'children': [
        if (parent) {'channel': 'device', 'name': 'Léo'},
      ],
    };
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'state') return state;
      calls.add(call);
      switch (call.method) {
        case 'startScreenShare':
          state['screenSharing'] = grant;
          state['screenUntilLock'] =
              grant && call.arguments['untilLock'] == true;
          return grant;
        case 'stopScreenShare':
          state['screenSharing'] = false;
          return null;
        case 'screenFrame':
        case 'sync':
          return null;
        default:
          fail('Appel inattendu ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Un partage prolongé reste visible et révocable après 2 minutes',
    (tester) async {
      await open(tester);
      await _tap(tester, 'Partager mon écran');
      expect(calls, isEmpty);
      expect(find.textContaining('sans te redemander'), findsOneWidget);
      await _tap(tester, 'Jusqu’au verrouillage');
      expect(calls.single.method, 'startScreenShare');
      expect(calls.single.arguments, {'untilLock': true});
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
      expect(find.textContaining('jusqu’au verrouillage'), findsOneWidget);
      await _tap(tester, 'Arrêter le partage');
      expect(calls.last.method, 'stopScreenShare');
      expect(find.text('Partager mon écran'), findsOneWidget);
      expect(calls.where((c) => c.method == 'startScreenShare'), hasLength(1));
    },
  );

  testWidgets('Annuler ou refuser ne lance aucun partage automatique', (
    tester,
  ) async {
    await open(tester);
    await _tap(tester, 'Partager mon écran');
    await _tap(tester, 'Annuler');
    expect(calls, isEmpty);
    grant = false;
    await _tap(tester, 'Partager mon écran');
    await _tap(tester, 'Jusqu’au verrouillage');
    expect(find.text('Partage annulé.'), findsOneWidget);
    expect(find.text('Arrêter le partage'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    grant = true;
    await _tap(tester, 'Partager mon écran');
    await _tap(tester, 'Pendant 2 minutes');
    expect(calls.last.arguments, {'untilLock': false});
    state['screenSharing'] = false;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Partager mon écran'), findsOneWidget);
    expect(calls, hasLength(2));
  });

  testWidgets(
    'Le parent peut fermer et rouvrir le direct sans lancer de capture',
    (tester) async {
      await open(tester, parent: true);
      await _tap(tester, 'Téléphones');
      await _tap(tester, 'Voir l’écran');
      expect(find.byType(SharedScreen), findsOneWidget);
      expect(calls.single.arguments, {'channel': 'device'});
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(calls, hasLength(1));
      await _tap(tester, 'Voir l’écran');
      expect(calls, hasLength(2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(find.byType(SharedScreen), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(calls.map((call) => call.method), ['screenFrame', 'screenFrame']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    },
  );
}
