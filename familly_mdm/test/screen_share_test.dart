import 'dart:async';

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
  test('Le transport et le décodage comptent dans la cadence du direct', () {
    Duration delay(int ms, {bool changed = true}) => screenReadDelay(
      elapsed: Duration(milliseconds: ms),
      visible: true,
      changed: changed,
      requesting: false,
    );
    expect(delay(30), const Duration(milliseconds: 10));
    expect(delay(65), Duration.zero);
    expect(delay(10, changed: false), const Duration(milliseconds: 90));
    expect(delay(1500, changed: false), Duration.zero);
  });

  testWidgets('Une seule lecture en vol et aucune reprise après fermeture', (
    tester,
  ) async {
    final arrival = Completer<Map<Object?, Object?>?>();
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SharedScreen(
          name: 'Léo',
          request: ScreenRequest(),
          invite: () async => throw StateError('Demande inattendue'),
          readReply: (_) async => null,
          readFrame: (previous) {
            expect(previous, isNull);
            reads++;
            return arrival.future;
          },
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(reads, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    arrival.complete({'unchanged': true});
    await tester.pump(const Duration(seconds: 2));
    expect(reads, 1);
  });

  late List<MethodCall> calls;
  late Map<String, Object> state;
  bool grant = true;
  bool? reply;

  Future<void> open(
    WidgetTester tester, {
    bool parent = false,
    bool invited = false,
    bool autoLock = true,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    calls = [];
    grant = true;
    reply = null;
    state = {
      'configured': true,
      'parent': parent,
      'admin': parent,
      if (parent && !autoLock) 'parentIdleMs': -1,
      'linked': !parent,
      if (invited) 'screenInvite': 'invite',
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
        case 'lock':
          state['admin'] = false;
          return null;
        case 'inviteScreen':
          return 'invite';
        case 'screenReply':
          return reply;
        case 'declineScreenInvite':
          state.remove('screenInvite');
          return null;
        case 'startScreenShare':
          state.remove('screenInvite');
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

  testWidgets('L’enfant peut refuser sans lancer le partage', (tester) async {
    await open(tester, invited: true);
    expect(find.text('Ton parent souhaite voir ton écran'), findsOneWidget);
    expect(find.text('Partager mon écran'), findsNothing);
    await _tap(tester, 'Refuser');
    expect(calls.single.method, 'declineScreenInvite');
    expect(calls.single.arguments, {'id': 'invite'});
    expect(find.byType(ScreenInvitationCard), findsNothing);
    expect(find.text('Partager mon écran'), findsOneWidget);
  });

  testWidgets('L’enfant choisit la durée et peut encore annuler dans Android', (
    tester,
  ) async {
    await open(tester, invited: true);
    await _tap(tester, 'Accepter');
    await _tap(tester, 'Annuler');
    expect(calls, isEmpty);
    await _tap(tester, 'Accepter');
    expect(calls, isEmpty);
    grant = false;
    await _tap(tester, 'Pendant 2 minutes');
    expect(calls.single.method, 'startScreenShare');
    expect(calls.single.arguments, {'inviteId': 'invite', 'untilLock': false});
    expect(find.text('Partage annulé.'), findsOneWidget);
    expect(find.text('Arrêter le partage'), findsNothing);
  });

  testWidgets('Une demande expirée pendant le choix ne démarre rien', (
    tester,
  ) async {
    await open(tester, invited: true);
    await _tap(tester, 'Accepter');
    state.remove('screenInvite');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    await _tap(tester, 'Jusqu’au verrouillage');
    expect(calls, isEmpty);
    expect(find.byType(ScreenInvitationCard), findsNothing);
  });

  Future<void> requestShare(WidgetTester tester, {bool autoLock = true}) async {
    await open(tester, parent: true, autoLock: autoLock);
    await _tap(tester, 'Téléphones');
    await _tap(tester, 'Voir l’écran');
    expect(calls.single.method, 'screenFrame');
    await _tap(tester, 'Demander le partage');
    expect(
      calls.firstWhere((call) => call.method == 'inviteScreen').arguments,
      {'channel': 'device'},
    );
    expect(calls.last.method, 'screenReply');
    expect(calls.last.arguments, {'channel': 'device', 'id': 'invite'});
    expect(find.text('Demande envoyée'), findsOneWidget);
    expect(find.text('Demander le partage'), findsNothing);
  }

  testWidgets('Le parent voit le refus sans nouvelle demande automatique', (
    tester,
  ) async {
    await requestShare(tester);
    reply = false;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Partage refusé'), findsOneWidget);
    expect(find.text('Demander le partage'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(calls.where((call) => call.method == 'inviteScreen'), hasLength(1));
    expect(calls.where((call) => call.method == 'screenReply'), hasLength(2));
  });

  testWidgets('L’accord est visible en attendant la première image', (
    tester,
  ) async {
    await requestShare(tester);
    reply = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Partage accepté'), findsOneWidget);
    expect(find.text('Demander le partage'), findsNothing);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    final before = calls.length;
    await tester.pump(const Duration(seconds: 5));
    expect(calls, hasLength(before));
  });

  testWidgets('Rouvrir la vue retrouve la réponse sans renvoyer la demande', (
    tester,
  ) async {
    await requestShare(tester);
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.byType(SharedScreen), findsNothing);
    expect(calls.where((call) => call.method == 'lock'), hasLength(1));
    final before = calls.length;
    reply = false;
    await tester.pump(const Duration(seconds: 5));
    expect(calls, hasLength(before));
    state['admin'] = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await _tap(tester, 'Téléphones');
    await _tap(tester, 'Voir l’écran');
    expect(find.text('Partage refusé'), findsOneWidget);
    expect(calls.where((call) => call.method == 'inviteScreen'), hasLength(1));
  });

  testWidgets('La demande sans réponse expire sans être renvoyée', (
    tester,
  ) async {
    await requestShare(tester, autoLock: false);
    await tester.pump(const Duration(minutes: 2));
    await tester.pumpAndSettle();
    expect(find.text('Demande expirée'), findsOneWidget);
    expect(find.text('Demander le partage'), findsOneWidget);
    expect(calls.where((call) => call.method == 'inviteScreen'), hasLength(1));
  });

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
