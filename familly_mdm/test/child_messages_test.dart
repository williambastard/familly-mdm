import 'dart:async';

import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');

void main() {
  late Map<String, Object> state;
  late List<MethodCall> calls;
  late List<Map<String, Object>> notices;
  bool failSend = false;
  Completer<void>? send;
  const message = {
    'id': 'note',
    'text': 'On se retrouve à la sortie !',
    'kind': 'message',
    'issued': 1800000000000,
    'read': false,
  };
  const time = {
    'minutes': 30,
    'remaining': 1200000,
    'renewAt': 1800000000000,
    'earned': 0,
    'numbers': <String>[],
    'successes': 0,
    'filter': false,
  };

  Future<void> start(
    WidgetTester tester, {
    bool parent = false,
    bool ios = false,
    bool locked = false,
    bool relay = true,
    bool admin = false,
    bool single = false,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(340, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    calls = [];
    failSend = false;
    send = null;
    notices = [];
    state = {
      'configured': true,
      'parent': parent,
      'admin': parent || admin,
      'owner': !parent && !ios,
      'guarded': !parent && !ios,
      'linked': !parent,
      'relay': relay,
      'ios': ios,
      'childNotices': notices,
      'childNotifications': false,
      'childMessageWindow': false,
      'children': [
        if (parent) {'channel': 'phone1', 'name': 'Léo', 'platform': 'android'},
        if (parent && !single)
          {'channel': 'phone2', 'name': 'Alice', 'platform': 'ios'},
      ],
      if (!ios && !parent)
        'time': {...time, 'locked': locked, 'accessBlocked': locked},
    };
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'state') return state;
      calls.add(call);
      switch (call.method) {
        case 'readChildNotices':
          for (final item in notices) {
            if (call.arguments['ids'].contains(item['id'])) item['read'] = true;
          }
          return null;
        case 'sendChildMessage':
          if (failSend) {
            throw PlatformException(
              code: 'mdm',
              message: 'Relais indisponible.',
            );
          }
          await send?.future;
          return null;
        case 'lock':
          state['admin'] = false;
          return null;
        case 'requestChildNotifications':
          state['childNotifications'] = true;
          return true;
        case 'requestChildMessageWindow':
          return null;
        case 'emergency':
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

  Future<void> changed(WidgetTester tester) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('requestsChanged'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('Choix du téléphone, validation et reprise après échec', (
    tester,
  ) async {
    await start(tester, parent: true, ios: true);
    await tap(tester, 'Envoyer un message');
    final button = find.widgetWithText(FilledButton, 'Envoyer');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tap(tester, 'Alice');
    expect(find.textContaining('synchronisation de l’iPhone'), findsOneWidget);
    final input = find.byType(TextField);
    for (final invalid in ['   ', '🙂' * 281]) {
      await tester.enterText(input, invalid);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
    }
    await tester.enterText(input, '  Rentre à 17 h.  ');
    await tester.pumpAndSettle();
    failSend = true;
    await tap(tester, 'Envoyer');
    expect(find.text('Relais indisponible.'), findsOneWidget);
    expect(find.text('  Rentre à 17 h.  '), findsOneWidget);
    failSend = false;
    await tap(tester, 'Envoyer');
    expect(calls.last.arguments, {
      'channel': 'phone2',
      'text': 'Rentre à 17 h.',
    });
    expect(find.text('Message envoyé au relais pour Alice.'), findsOneWidget);
  });

  testWidgets('Le raccourci de la fiche envoie une seule fois à cet appareil', (
    tester,
  ) async {
    await start(tester, parent: true);
    await tap(tester, 'Téléphones');
    final shortcut = find.byKey(const ValueKey(('message', 'phone2')));
    await tester.scrollUntilVisible(
      shortcut,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.textContaining('synchronisation de l’iPhone'), findsOneWidget);
    await tap(tester, 'À table !');
    send = Completer<void>();
    await tester.tap(find.text('Envoyer'));
    await tester.pump();
    await tester.tap(find.text('Envoi…'));
    await tester.pump();
    expect(calls.single.arguments, {'channel': 'phone2', 'text': 'À table !'});
    send!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets(
    'Le brouillon disparaît au verrouillage et le relais est requis',
    (tester) async {
      await start(tester, parent: true, single: true);
      await tap(tester, 'Envoyer un message');
      await tap(tester, 'Appelle-moi');
      state['admin'] = false;
      await changed(tester);
      expect(find.text('Appelle-moi'), findsNothing);
      expect(find.text('Envoyer un message'), findsNothing);
      expect(calls, isEmpty);
      state['admin'] = true;
      state['relay'] = false;
      await changed(tester);
      expect(find.text('Configurer le relais'), findsOneWidget);
      expect(find.text('Envoyer un message'), findsNothing);
    },
  );

  testWidgets('Seul un Android enfant en mode limité demande la superposition', (
    tester,
  ) async {
    const title = 'Afficher les messages pendant les jeux';
    await start(tester);
    expect(find.text(title), findsNothing);
    state['owner'] = false;
    state['guarded'] = false;
    await changed(tester);
    await tap(tester, title);
    expect(calls.single.method, 'requestChildMessageWindow');
    expect(find.text(title), findsOneWidget);
    state['childMessageWindow'] = true;
    await changed(tester);
    expect(find.text(title), findsNothing);
    expect(find.text('Activer les notifications'), findsOneWidget);
    state['childMessageWindow'] = false;
    state['ios'] = true;
    await changed(tester);
    expect(find.text(title), findsNothing);
  });

  for (final ios in [true, false]) {
    testWidgets('Lecture, synchronisation et historique enfant (iOS=$ios)', (
      tester,
    ) async {
      await start(tester, ios: ios);
      if (!ios) expect(find.text('Ton temps restant'), findsOneWidget);
      await tap(tester, 'Activer les notifications');
      expect(calls.single.method, 'requestChildNotifications');
      notices.add({...message});
      await changed(tester);
      expect(find.text('Message de ton parent'), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(find.text('J’ai lu'), findsOneWidget);
      await changed(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      notices.insert(0, {
        ...message,
        'id': 'answer',
        'text': 'Dessin',
        'kind': 'denied',
      });
      await changed(tester);
      await tap(tester, 'J’ai lu');
      expect(calls.last.arguments, {
        'ids': ['note'],
      });
      expect(find.text('Demande refusée'), findsOneWidget);
      await tap(tester, 'J’ai lu');
      await changed(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Demande refusée · Dessin'), findsOneWidget);
      await tap(tester, 'Mes notifications');
      expect(find.text('Dessin'), findsOneWidget);
      await tap(tester, 'Fermer');
      expect(calls.where((c) => c.method == 'readChildNotices'), hasLength(2));
    });
  }

  testWidgets('La fin du quota ne coupe pas la lecture du message', (
    tester,
  ) async {
    await start(tester);
    notices.add({...message});
    await changed(tester);
    expect(find.text('J’ai lu'), findsOneWidget);
    state['time'] = {...time, 'locked': true, 'remaining': 0};
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('timeChanged', state['time']),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    await tap(tester, 'J’ai lu');
    expect(find.text('Time Out !'), findsOneWidget);
    expect(find.text('Demander une application'), findsNothing);
    expect(notices.single['read'], isTrue);
  });

  testWidgets(
    'Le message reste lisible en pause sans déverrouiller le téléphone',
    (tester) async {
      await start(tester, locked: true);
      notices.add({...message, 'text': 'a' * 280});
      await changed(tester);
      await tap(tester, 'J’ai lu');
      expect(find.text('Accès bloqué'), findsOneWidget);
      expect(find.text('Demander une application'), findsNothing);
      await tap(tester, 'Appel d’urgence');
      expect(calls.last.method, 'emergency');
    },
  );

  testWidgets(
    'Attendre la fermeture du formulaire et la sortie du mode administrateur',
    (tester) async {
      await start(tester, admin: true);
      notices.add({...message});
      await changed(tester);
      expect(find.text('Message de ton parent'), findsNothing);
      await tester.tap(find.byTooltip('Verrouiller'));
      await tester.pumpAndSettle();
      await tap(tester, 'J’ai lu');
      await tester.scrollUntilVisible(
        find.text('Recevoir une réponse'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(tester, 'Recevoir une réponse');
      notices.add({...message, 'id': 'second'});
      await changed(tester);
      expect(find.text('Message de ton parent'), findsNothing);
      await tap(tester, 'Annuler');
      expect(find.text('Message de ton parent'), findsOneWidget);
      await tap(tester, 'J’ai lu');
    },
  );
}
