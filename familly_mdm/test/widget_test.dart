import 'dart:async';

import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _password = 'une phrase familiale';
const _child = {'channel': 'abcdef0123456789abcdef0123456789', 'name': 'Alice'};
const _time = {
  'minutes': 30,
  'remaining': 1800000,
  'earned': 0,
  'renewAt': 1798272000000,
  'locked': false,
  'bonus': 0,
  'level': 0,
  'numbers': <String>[],
  'filter': false,
  'repeat': false,
  'successes': 0,
};
final _timeout = {
  ..._time,
  'remaining': 0,
  'locked': true,
  'numbers': ['0612345678'],
  'filter': true,
  'bonus': 7,
  'successes': 4,
  'exercise': {
    'id': '123/4',
    'subject': 'Mathématiques',
    'question': '12 + 5 = ?',
    'choices': ['14', '15', '16', '17'],
  },
};
const _request = {
  'id': '51edb3c9-6785-4c6c-8136-de6cae83881b',
  'packageName': 'org.example.dessin',
  'label': 'Dessin',
  'version': '2.1',
  'size': 1048576,
  'createdAt': 1798131600000,
  'sha256': '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
  'signerSha256':
      'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789',
  'status': 'pending',
};

class _Phone {
  _Phone({
    bool owner = true,
    bool configured = true,
    bool parent = false,
    bool parentOnly = false,
  }) : state = {
         'owner': owner,
         'guarded': owner,
         'debug': false,
         'configured': configured,
         'parent': parent,
         if (parentOnly) 'parentOnly': true,
         'admin': false,
         'linked': false,
         'relay': false,
         'server': '',
         'children': [],
         'requests': [],
       };

  _Phone.iphone({bool configured = true})
    : this(
        owner: false,
        parent: true,
        configured: configured,
        parentOnly: true,
      );

  final Map<String, Object> state;
  final actions = <MethodCall>[];

  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'state') return state;
    actions.add(call);
    switch (call.method) {
      case 'create':
        state['parent'] = call.arguments['parent'];
        state['configured'] = true;
        state['admin'] = true;
      case 'unlock':
        if (call.arguments['password'] != _password) {
          throw PlatformException(
            code: 'mdm',
            message: 'Mot de passe incorrect.',
          );
        }
        state['admin'] = true;
      case 'lock':
        state['admin'] = false;
      case 'setTime':
        state['time'] = {..._time, ...call.arguments as Map};
      case 'call':
      case 'emergency':
      case 'callFilter':
        break;
      case 'answerExercise':
        state['time'] = {..._time, 'remaining': 420000, 'earned': 420000};
        return 'Bravo ! Tu as gagné 7 min.';
      case 'pick':
        state['requests'] = [_request];
        return true;
      case 'decide':
        state['requests'] = [
          {
            ..._request,
            'status': call.arguments['approve'] ? 'installing' : 'denied',
          },
        ];
      case 'addChild':
        state['children'] = [_child];
      case 'import':
        state['requests'] = [
          {..._request, 'channel': _child['channel'], 'child': _child['name']},
        ];
      case 'respond':
        return 'réponse chiffrée de test';
      default:
        fail('Appel natif inattendu (${call.method})');
    }
    return null;
  }

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, handle);
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _create(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField).first, _password);
  await tester.enterText(find.byType(TextField).last, _password);
  await _tap(tester, 'Créer le compte');
}

Future<void> _unlock(WidgetTester tester, {bool parent = false}) async {
  if (!parent) await _tap(tester, 'Espace parent');
  await tester.enterText(find.byType(TextField), _password);
  await _tap(tester, 'Déverrouiller');
}

void _backgroundAndResume(WidgetTester tester, _Phone phone) {
  phone.state['admin'] = false;
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  testWidgets('Un appareil géré est toujours configuré pour un enfant', (
    tester,
  ) async {
    final phone = _Phone(configured: false);
    await phone.start(tester);
    expect(find.text('À qui est ce téléphone ?'), findsNothing);
    expect(find.text('Parent'), findsNothing);
    expect(find.byType(TextField), findsNWidgets(2));
    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      expect(field.obscureText, isTrue);
    }
    await _create(tester);
    expect(phone.actions.single.method, 'create');
    expect(phone.actions.single.arguments, {
      'password': _password,
      'parent': false,
      'cleanup': true,
    });
    expect(find.text('Applications'), findsWidgets);
  });

  testWidgets('Un parent peut conserver les applications à l’inscription', (
    tester,
  ) async {
    final phone = _Phone(configured: false);
    await phone.start(tester);
    expect(find.textContaining('définitivement'), findsOneWidget);
    await _tap(tester, 'Nettoyer ce téléphone');
    await _create(tester);
    expect(phone.actions.single.arguments['cleanup'], isFalse);
  });

  testWidgets(
    'Time Out limite les actions, le canal valide le cinquième succès',
    (tester) async {
      final phone = _Phone();
      phone.state['time'] = _timeout;
      await phone.start(tester);
      expect(find.text('Time Out !'), findsOneWidget);
      expect(find.text('Demander une application'), findsNothing);
      expect(find.text('4 / 5 bonnes réponses'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Time Out !'), findsOneWidget);
      await _tap(tester, '0612345678');
      expect(phone.actions.single.method, 'call');
      expect(phone.actions.single.arguments, {'number': '0612345678'});
      await _tap(tester, 'Appel d’urgence');
      expect(phone.actions.last.method, 'emergency');
      await _tap(tester, '17');
      expect(phone.actions.last.method, 'answerExercise');
      expect(phone.actions.last.arguments, {'id': '123/4', 'choice': 3});
      expect(find.text('Time Out !'), findsNothing);
      expect(find.text('Demander une application'), findsOneWidget);
      expect(find.text('Bravo ! Tu as gagné 7 min.'), findsOneWidget);
    },
  );

  testWidgets(
    'Le service ferme une fenêtre ouverte et renouvelle sans relancer Flutter',
    (tester) async {
      final phone = _Phone();
      phone.state['time'] = _time;
      phone.state['linked'] = true;
      await phone.start(tester);
      await _tap(tester, 'Recevoir une réponse');
      expect(find.byType(AlertDialog), findsOneWidget);
      Future<void> transition(Map<String, Object> value) async {
        phone.state['time'] = value;
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          _channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('timeChanged', value),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      await transition({
        ..._time,
        'locked': true,
        'remaining': 0,
        'numbers': ['0612345678'],
      });
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Time Out !'), findsOneWidget);
      expect(find.text('0612345678'), findsNothing);
      expect(find.text('Appel d’urgence'), findsOneWidget);
      expect(find.textContaining('bonnes réponses'), findsNothing);
      await transition(_time);
      expect(find.text('Time Out !'), findsNothing);
      expect(find.text('Demander une application'), findsOneWidget);
      await _tap(tester, 'Espace parent');
      await transition(_timeout);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Appel d’urgence'), findsOneWidget);
    },
  );

  testWidgets(
    'Le parent règle le quota, les numéros et le bonus après authentification',
    (tester) async {
      final phone = _Phone();
      phone.state['time'] = _time;
      await phone.start(tester);
      expect(find.text('Réglages'), findsNothing);
      await _unlock(tester);
      await _tap(tester, 'Réglages');
      await _tap(tester, 'Temps d’écran');
      expect(find.text('30'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '0');
      await _tap(tester, 'Enregistrer');
      expect(find.text('De 1 à 1 440 minutes'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '45');
      await tester.enterText(
        find.byType(TextFormField).last,
        '06 12 34 56 78\n+442079460000',
      );
      await _tap(tester, 'Gagner du temps');
      expect(find.text('10'), findsOneWidget);
      await _tap(tester, 'CE2');
      await _tap(tester, '4ᵉ');
      await tester.enterText(find.byType(TextFormField).last, '9');
      await _tap(tester, 'Enregistrer');
      expect(phone.actions.last.method, 'setTime');
      expect(phone.actions.last.arguments, {
        'minutes': 45,
        'numbers': ['06 12 34 56 78', '+442079460000'],
        'bonus': 9,
        'repeat': false,
        'level': 5,
      });
    },
  );

  testWidgets('Le mode parent est accessible sur un téléphone non géré', (
    tester,
  ) async {
    final phone = _Phone(configured: false, owner: false);
    await phone.start(tester);
    expect(find.textContaining('Mode limité'), findsOneWidget);
    await _tap(tester, 'Parent');
    expect(find.textContaining('Mode limité'), findsNothing);
    await _create(tester);
    expect(phone.actions.single.method, 'create');
    expect(phone.actions.single.arguments, {
      'password': _password,
      'parent': true,
    });
    expect(find.text('Demander une application'), findsNothing);
    expect(find.text('Associer un téléphone'), findsOneWidget);
  });

  testWidgets('L’iPhone crée uniquement un compte parent et associe Android', (
    tester,
  ) async {
    final phone = _Phone.iphone(configured: false);
    await phone.start(tester);
    expect(find.text('Espace parent'), findsOneWidget);
    expect(find.textContaining('téléphone Android'), findsOneWidget);
    expect(find.text('À qui est ce téléphone ?'), findsNothing);
    expect(find.text('Enfant'), findsNothing);
    expect(find.text('Nettoyer ce téléphone'), findsNothing);
    await _create(tester);
    expect(phone.actions.single.method, 'create');
    expect(phone.actions.single.arguments, {
      'password': _password,
      'parent': true,
    });
    expect(find.text('Applications'), findsNothing);
    expect(find.text('Demander une application'), findsNothing);
    await _tap(tester, 'Associer un téléphone');
    expect(
      find.textContaining('Réglages → Code d’association'),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField).last).obscureText,
      isTrue,
    );
    await tester.enterText(find.byType(TextField).first, 'Alice');
    await tester.enterText(find.byType(TextField).last, 'code de test');
    await _tap(tester, 'Associer');
    expect(phone.actions.last.method, 'addChild');
    expect(phone.actions.last.arguments, {
      'name': 'Alice',
      'code': 'code de test',
    });
    expect(find.text('Recevoir une demande'), findsOneWidget);
    await _tap(tester, 'Téléphones');
    expect(find.text('Alice'), findsOneWidget);
    await _tap(tester, 'Réglages');
    expect(find.text('Relais familial'), findsOneWidget);
    expect(find.text('Temps d’écran'), findsNothing);
    expect(find.text('Contrôler les installations'), findsNothing);
    expect(find.text('Code d’association'), findsNothing);
  });

  testWidgets('L’iPhone importe et refuse une demande après déverrouillage', (
    tester,
  ) async {
    final phone = _Phone.iphone();
    phone.state['children'] = [_child];
    await phone.start(tester);
    expect(find.text('Recevoir une demande'), findsNothing);
    await _unlock(tester, parent: true);
    await _tap(tester, 'Recevoir une demande');
    await tester.enterText(find.byType(TextField), 'demande chiffrée');
    await _tap(tester, 'Importer');
    expect(phone.actions.last.method, 'import');
    expect(phone.actions.last.arguments, {'token': 'demande chiffrée'});
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Dessin'), findsOneWidget);
    await _tap(tester, 'Refuser');
    await tester.tap(find.widgetWithText(FilledButton, 'Refuser'));
    await tester.pumpAndSettle();
    expect(phone.actions.last.method, 'respond');
    expect(phone.actions.last.arguments, {
      'id': _request['id'],
      'approve': false,
      'channel': _child['channel'],
    });
    expect(find.text('réponse chiffrée de test'), findsOneWidget);
    _backgroundAndResume(tester, phone);
    await tester.pumpAndSettle();
    expect(find.text('Déverrouiller'), findsOneWidget);
    expect(find.text('Alice'), findsNothing);
    expect(find.text('réponse chiffrée de test'), findsNothing);
  });

  testWidgets('Une réponse tardive reste masquée après la sortie de l’iPhone', (
    tester,
  ) async {
    final phone = _Phone.iphone();
    phone.state['children'] = [_child];
    phone.state['requests'] = [
      {..._request, 'channel': _child['channel'], 'child': _child['name']},
    ];
    await phone.start(tester);
    await _unlock(tester, parent: true);
    final pending = Completer<String>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      (call) => call.method == 'respond' ? pending.future : phone.handle(call),
    );
    await _tap(tester, 'Autoriser');
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Autoriser'),
      ),
    );
    await tester.pump();
    _backgroundAndResume(tester, phone);
    await tester.pump();
    pending.complete('réponse tardive');
    await tester.pumpAndSettle();
    expect(find.text('Déverrouiller'), findsOneWidget);
    expect(find.text('réponse tardive'), findsNothing);
    expect(find.text('Dessin'), findsNothing);
  });

  testWidgets('La validation précède la création du compte', (tester) async {
    final phone = _Phone(configured: false);
    await phone.start(tester);
    await tester.enterText(find.byType(TextField).first, 'trop bref');
    await _tap(tester, 'Créer le compte');
    expect(
      find.text('Choisissez un mot de passe de 10 à 128 caractères.'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField).first, _password);
    await tester.enterText(find.byType(TextField).last, 'une autre phrase');
    await _tap(tester, 'Créer le compte');
    expect(
      find.text('Les deux mots de passe sont différents.'),
      findsOneWidget,
    );
    expect(phone.actions, isEmpty);
  });

  testWidgets('Une demande enfant ne déclenche aucune décision', (
    tester,
  ) async {
    final phone = _Phone();
    await phone.start(tester);
    await _tap(tester, 'Demander une application');
    expect(find.text('Dessin'), findsOneWidget);
    expect(find.text('En attente'), findsWidgets);
    expect(find.text('Refuser'), findsNothing);
    expect(find.text('Autoriser'), findsNothing);
    expect(find.text('Réglages'), findsNothing);
    expect(phone.actions.single.method, 'pick');
  });

  testWidgets('Un mot de passe refusé laisse les réglages verrouillés', (
    tester,
  ) async {
    final phone = _Phone();
    await phone.start(tester);
    await _tap(tester, 'Espace parent');
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'mot de passe erroné');
    await _tap(tester, 'Déverrouiller');
    expect(phone.actions.single.method, 'unlock');
    expect(find.text('Mot de passe incorrect.'), findsOneWidget);
    expect(find.text('mot de passe erroné'), findsNothing);
    expect(find.text('Réglages'), findsNothing);
  });

  testWidgets('Le téléphone du parent démarre verrouillé', (tester) async {
    final phone = _Phone(owner: false, parent: true);
    await phone.start(tester);
    expect(find.text('Déverrouiller'), findsOneWidget);
    expect(find.text('Demander une application'), findsNothing);
    expect(find.text('Réglages'), findsNothing);
    expect(phone.actions, isEmpty);
  });

  testWidgets('Les décisions locales requièrent une session active', (
    tester,
  ) async {
    final phone = _Phone();
    phone.state['requests'] = [_request];
    await phone.start(tester);
    expect(find.text('Autoriser'), findsNothing);
    await _unlock(tester);
    expect(phone.actions.single.method, 'unlock');
    expect(find.text('Refuser'), findsOneWidget);
    expect(find.text('Autoriser'), findsOneWidget);
    await _tap(tester, 'Autoriser');
    expect(find.text('Autoriser cette version ?'), findsOneWidget);
    expect(phone.actions, hasLength(1));
    // MainActivity.onPause closes the native session while a dialog is open.
    _backgroundAndResume(tester, phone);
    await tester.pumpAndSettle();
    expect(find.text('Autoriser cette version ?'), findsNothing);
    expect(find.text('Autoriser'), findsNothing);
    expect(find.text('Refuser'), findsNothing);
    expect(find.text('Demander une application'), findsOneWidget);
  });

  testWidgets('Une décision doit être confirmée et viser le bon APK', (
    tester,
  ) async {
    final phone = _Phone();
    phone.state['requests'] = [_request];
    await phone.start(tester);
    await _unlock(tester);
    await _tap(tester, 'Autoriser');
    await _tap(tester, 'Annuler');
    expect(phone.actions, hasLength(1));
    await _tap(tester, 'Refuser');
    await tester.tap(find.widgetWithText(FilledButton, 'Refuser'));
    await tester.pumpAndSettle();
    expect(phone.actions.last.method, 'decide');
    expect(phone.actions.last.arguments, {
      'id': _request['id'],
      'approve': false,
    });
    expect(find.text('Refusée'), findsOneWidget);
    expect(find.text('Autoriser'), findsNothing);
    await tester.pump(const Duration(minutes: 2));
    await tester.pumpAndSettle();
    expect(phone.actions.last.method, 'lock');
    expect(find.text('Demander une application'), findsOneWidget);
  });

  testWidgets('Le mode limité empêche une autorisation locale', (tester) async {
    final phone = _Phone(owner: false);
    phone.state['requests'] = [_request];
    await phone.start(tester);
    await _unlock(tester);
    expect(find.text('Mode limité'), findsOneWidget);
    final allow = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Autoriser'),
    );
    expect(allow.onPressed, isNull);
    expect(phone.actions.single.method, 'unlock');
  });

  testWidgets(
    'Le parent répond au téléphone associé sans installer localement',
    (tester) async {
      final phone = _Phone(owner: false, parent: true);
      await phone.start(tester);
      phone.state['children'] = [_child];
      phone.state['requests'] = [
        {..._request, 'channel': _child['channel'], 'child': _child['name']},
      ];
      await _unlock(tester, parent: true);
      expect(find.text('Alice'), findsOneWidget);
      await _tap(tester, 'Autoriser');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Autoriser'),
        ),
      );
      await tester.pumpAndSettle();
      expect(phone.actions.map((action) => action.method), [
        'unlock',
        'respond',
      ]);
      expect(phone.actions.last.arguments, {
        'id': _request['id'],
        'approve': true,
        'channel': _child['channel'],
      });
      expect(find.text('réponse chiffrée de test'), findsOneWidget);
    },
  );
}
