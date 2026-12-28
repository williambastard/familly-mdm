import 'dart:async';

import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _password = 'une phrase familiale';
const _child = {'channel': 'abcdef0123456789abcdef0123456789', 'name': 'Alice'};
const _checkUpdates = 'Vérifier les mises à jour';
const _updates = {
  'managedUpdates': true,
  'appVersion': '0.1.0 (10)',
  'appUpdate': {'checkedAt': 0, 'failed': false, 'availableVersion': ''},
};
const _catalog = {
  'version': 1,
  'perGrade': 15600,
  'downloaded': false,
  'available': true,
  'checkedAt': 0,
  'failed': false,
};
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
  'questionsPerSeries': 5,
  'seriesPerDay': 1,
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
  'source': 'play',
  'label': 'Dessin',
  'version': '',
  'size': 0,
  'createdAt': 1798131600000,
  'sha256': '5deeb0184903fb63e47e98fe1acfba3a5750ff3b8fbaef1da1d61d24891de015',
  'signerSha256': '',
  'status': 'pending',
};

class _Phone {
  _Phone({
    bool owner = true,
    bool configured = true,
    bool parent = false,
    bool ios = false,
  }) : state = {
         'owner': owner,
         'guarded': owner,
         'debug': false,
         'configured': configured,
         'parent': parent,
         if (ios) 'ios': true,
         'admin': false,
         'linked': false,
         'relay': false,
         'server': '',
         'children': [],
         'requests': [],
       };

  _Phone.iphone({bool configured = true})
    : this(owner: false, parent: true, configured: configured, ios: true);

  final Map<String, Object> state;
  final actions = <MethodCall>[];
  final loginVisibility = <bool>[];
  String availableVersion = '';
  Future<void>? pendingCheck;
  Map<String, Object>? afterMistake;

  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'state') return state;
    if (call.method == 'parentLogin') {
      expect(state['owner'], isTrue);
      expect(state['admin'], isFalse);
      loginVisibility.add(call.arguments as bool);
      return null;
    }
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
      case 'connectGoogleChild':
        expect(state['admin'], isTrue);
        expect(state['owner'], isTrue);
        expect(state['parent'], isFalse);
        state['admin'] = false;
      case 'configureDevice':
        expect(state['admin'], isTrue);
        expect(state['owner'], isTrue);
        expect(state['parent'], isFalse);
        expect(call.arguments, isNull);
        state['admin'] = false;
      case 'switchToParent':
        expect(state['admin'], isTrue);
        expect(state['owner'], isFalse);
        expect(state['parent'], isFalse);
        state['parent'] = true;
      case 'setTime':
        state['time'] = {..._time, ...call.arguments as Map};
      case 'resetTime':
        expect(state['admin'], isTrue);
        state['time'] = {
          ...state['time'] as Map,
          'used': 0,
          'remaining': 1800000,
          'locked': false,
        };
      case 'restoreAccess':
        expect(state['admin'], isTrue);
        state['time'] = _timeout;
        return 'Blocage parental levé.';
      case 'checkAppUpdate':
        await pendingCheck;
        state['appUpdate'] = {
          'checkedAt': DateTime(2026, 12, 25, 9, 5).millisecondsSinceEpoch,
          'failed': false,
          'availableVersion': availableVersion,
        };
      case 'refreshCatalog':
        state['catalog'] = {
          ..._catalog,
          'version': 2,
          'downloaded': true,
          'checkedAt': DateTime(2026, 12, 25, 9, 5).millisecondsSinceEpoch,
        };
        return 'Exercices mis à jour.';
      case 'call':
      case 'emergency':
      case 'callFilter':
        break;
      case 'answerExercise':
        if (afterMistake case final next?) {
          state['time'] = next;
          afterMistake = null;
          return null;
        }
        state['time'] = {..._time, 'remaining': 420000, 'earned': 420000};
        return 'Bravo ! Tu as gagné 7 min.';
      case 'requestAppStore':
        state['requests'] = [
          {..._request, 'source': 'appstore', 'packageName': '12345678'},
        ];
      case 'openAppStore':
        return null;
      case 'switchToChild':
        expect(state['admin'], isTrue);
        expect(state['owner'], isFalse);
        expect(state['children'], isEmpty);
        state['parent'] = false;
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
    await _tap(tester, 'Réglages');
    expect(find.text('Passer en mode Parent'), findsNothing);
  });

  testWidgets('Un parent peut conserver les applications à l’inscription', (
    tester,
  ) async {
    final phone = _Phone(configured: false);
    await phone.start(tester);
    expect(find.textContaining('définitivement'), findsOneWidget);
    expect(
      find.textContaining('la galerie et l’appareil photo'),
      findsOneWidget,
    );
    await _tap(tester, 'Nettoyer ce téléphone');
    await _create(tester);
    expect(phone.actions.single.arguments['cleanup'], isFalse);
  });

  testWidgets('Les réglages signalent les restrictions Android manquantes', (
    tester,
  ) async {
    const warning = 'Restrictions inactives • mode avion.';
    final phone = _Phone();
    phone.state['deviceWarning'] = warning;
    phone.state['guarded'] = false;
    await phone.start(tester);
    expect(find.text(warning), findsNothing);
    await _unlock(tester);
    await _tap(tester, 'Réglages');
    expect(find.text('Protection à vérifier'), findsOneWidget);
    expect(find.text(warning), findsOneWidget);
  });

  for (final blocked in [false, true]) {
    final title = blocked ? 'Accès bloqué' : 'Time Out !';
    testWidgets(
      'Configuration depuis « $title » sans rendre la main à l’enfant',
      (tester) async {
        final phone = _Phone();
        phone.state['time'] = blocked
            ? {..._time, 'locked': true, 'accessBlocked': true}
            : _timeout;
        await phone.start(tester);
        const action = 'Paramètres Android';
        expect(find.text(title), findsOneWidget);
        expect(find.text(action), findsNothing);
        await _unlock(tester);
        expect(find.textContaining('Le temps est aussi écoulé'), findsNothing);
        expect(
          find.text('Modifier le temps d’écran'),
          blocked ? findsNothing : findsOneWidget,
        );
        expect(find.text(action), findsNothing);
        await _tap(tester, 'Téléphone');
        expect(find.textContaining('5 min maximum'), findsOneWidget);
        await _tap(tester, action);
        expect(find.textContaining('rien à confirmer'), findsOneWidget);
        expect(find.textContaining('Revenez dans Familly'), findsOneWidget);
        await _tap(tester, 'Annuler');
        expect(phone.actions.map((c) => c.method), ['unlock']);
        await _tap(tester, action);
        await _tap(tester, 'Ouvrir les paramètres');
        _backgroundAndResume(tester, phone);
        await tester.pumpAndSettle();
        expect(phone.actions.map((c) => c.method), [
          'unlock',
          'configureDevice',
        ]);
        expect(find.text(action), findsNothing);
        expect(find.text('Réglages'), findsNothing);
        expect(find.text(title), findsOneWidget);
        expect(find.text('Appel d’urgence'), findsOneWidget);
        if (!blocked) {
          expect(find.text('4 / 5 bonnes réponses'), findsOneWidget);
        }
      },
    );
  }

  testWidgets('Le parent peut aussi ouvrir Android avant la fin du quota', (
    tester,
  ) async {
    final phone = _Phone()..state['time'] = _time;
    await phone.start(tester);
    expect(find.text('Paramètres Android'), findsNothing);
    await _unlock(tester);
    await _tap(tester, 'Téléphone');
    await _tap(tester, 'Paramètres Android');
    expect(phone.actions.map((c) => c.method), ['unlock']);
    await _tap(tester, 'Ouvrir les paramètres');
    expect(phone.actions.last.method, 'configureDevice');
    expect(find.text('Espace parent'), findsOneWidget);
    expect(find.text('Demander sur Google Play'), findsOneWidget);
  });

  testWidgets('Le guide Android se ferme avec la session parent', (
    tester,
  ) async {
    final phone = _Phone()..state['time'] = _timeout;
    await phone.start(tester);
    await _unlock(tester);
    await _tap(tester, 'Téléphone');
    await _tap(tester, 'Paramètres Android');
    expect(find.text('Ouvrir les paramètres'), findsOneWidget);
    _backgroundAndResume(tester, phone);
    await tester.pumpAndSettle();
    expect(find.text('Ouvrir les paramètres'), findsNothing);
    expect(find.text('Time Out !'), findsOneWidget);
    expect(phone.actions.map((c) => c.method), ['unlock']);
  });

  testWidgets('Un parent peut rendre le quota du jour sans changer la durée', (
    tester,
  ) async {
    final phone = _Phone()
      ..state['time'] = {
        ..._timeout,
        'used': 1800000,
        'profiles': {'revision': 'v1', 'children': []},
      };
    const reset = 'Réinitialiser le compteur';
    await phone.start(tester);
    expect(find.text(reset), findsNothing);
    await _unlock(tester);
    expect(find.text('Temps utilisé · 30 min 00 s'), findsOneWidget);
    await _tap(tester, reset);
    expect(find.textContaining('remis à zéro'), findsOneWidget);
    expect(find.textContaining('bonus restants'), findsOneWidget);
    expect(find.textContaining('30 min du jour'), findsOneWidget);
    await _tap(tester, 'Annuler');
    expect(phone.actions.map((c) => c.method), ['unlock']);
    await _tap(tester, reset);
    await _tap(tester, 'Réinitialiser');
    expect(phone.actions.map((c) => c.method), ['unlock', 'resetTime']);
    expect(phone.actions.last.arguments, {'revision': 'v1', 'slot': 0});
    expect(find.text('30 min 00 s restantes'), findsOneWidget);
    expect(find.text('Temps utilisé · 0 min 00 s'), findsOneWidget);
    await tester.tap(find.byTooltip('Verrouiller'));
    await tester.pumpAndSettle();
    expect(find.text(reset), findsNothing);
    expect(find.text('Time Out !'), findsNothing);
  });

  testWidgets('Un profil familial fermé renvoie au compteur du parent', (
    tester,
  ) async {
    final phone = _Phone()
      ..state['time'] = {
        ..._time,
        'needsProfile': true,
        'profiles': {
          'familyManaged': true,
          'revision': 'v1',
          'children': [
            {'name': 'Léa', 'planned': true},
          ],
        },
      };
    await phone.start(tester);
    await _unlock(tester);
    expect(find.textContaining('réinitialiser le temps partagé'), findsOneWidget);
    expect(find.text('Réinitialiser le compteur d’un profil'), findsNothing);
  });

  testWidgets('Verrouiller la session annule la remise à zéro', (tester) async {
    final phone = _Phone()
      ..state['time'] = {
        ..._timeout,
        'profiles': {'revision': 'v1', 'children': []},
      };
    await phone.start(tester);
    await _unlock(tester);
    await _tap(tester, 'Réinitialiser le compteur');
    _backgroundAndResume(tester, phone);
    await tester.pumpAndSettle();
    expect(find.text('Réinitialiser'), findsNothing);
    expect(find.text('Time Out !'), findsOneWidget);
    expect(phone.actions.map((c) => c.method), ['unlock']);
  });

  testWidgets('Un appareil avec planning renvoie au compteur commun', (
    tester,
  ) async {
    final phone = _Phone()
      ..state['time'] = {
        ..._timeout,
        'shared': true,
        'profiles': {'revision': 'v1', 'children': []},
      };
    await phone.start(tester);
    await _unlock(tester);
    expect(find.textContaining('réinitialiser le temps partagé'), findsOneWidget);
    expect(find.text('Réinitialiser le compteur'), findsNothing);
    expect(find.text('Modifier le temps d’écran'), findsNothing);
  });

  testWidgets(
    'Le parent prolonge le temps depuis l’accueil sans ouvrir Android',
    (tester) async {
      final phone = _Phone()..state['time'] = _timeout;
      await phone.start(tester);
      const action = 'Modifier le temps d’écran';
      expect(find.text(action), findsNothing);
      await _unlock(tester);
      expect(find.text('Rétablir l’accès à ce téléphone'), findsNothing);
      await _tap(tester, action);
      await tester.enterText(find.byType(TextFormField).first, '45');
      await _tap(tester, 'Enregistrer');
      expect(phone.actions.map((c) => c.method), ['unlock', 'setTime']);
      expect(phone.actions.last.arguments['minutes'], 45);
      expect(phone.actions.last.arguments['numbers'], ['0612345678']);
      expect(phone.actions.last.arguments['bonus'], 7);
      expect(find.text(action), findsNothing);
    },
  );

  testWidgets(
    'Seul le parent peut lancer la connexion Google sur Android géré',
    (tester) async {
      final phone = _Phone()..state['time'] = _time;
      await phone.start(tester);
      expect(find.text('Compte Google enfant'), findsNothing);
      await _unlock(tester);
      await _tap(tester, 'Téléphone');
      await _tap(tester, 'Compte Google enfant');
      expect(find.textContaining('les boutiques pourront'), findsOneWidget);
      await _tap(tester, 'Annuler');
      expect(phone.actions.map((c) => c.method), ['unlock']);
      await _tap(tester, 'Compte Google enfant');
      await _tap(tester, 'Continuer avec Google');
      expect(phone.actions.map((c) => c.method), [
        'unlock',
        'connectGoogleChild',
      ]);
      expect(phone.actions.last.arguments, isNull);
      expect(find.text('Espace parent'), findsOneWidget);
      expect(find.text('Compte Google enfant'), findsNothing);
    },
  );

  for (final option in {
    'Reprendre la supervision': 'resume',
    'Vérifier les services Google Play': 'updateServices',
  }.entries) {
    testWidgets(
      'Family Link · ${option.key} sans ajouter à nouveau le compte',
      (tester) async {
        final phone = _Phone()..state['time'] = _time;
        await phone.start(tester);
        await _unlock(tester);
        await _tap(tester, 'Téléphone');
        await _tap(tester, 'Compte Google enfant');
        expect(find.textContaining('« Suivant »'), findsOneWidget);
        await _tap(tester, option.key);
        expect(phone.actions.map((e) => e.method), [
          'unlock',
          'connectGoogleChild',
        ]);
        expect(phone.actions.last.arguments, {'step': option.value});
        expect(find.text('Espace parent'), findsOneWidget);
      },
    );
  }

  testWidgets('Le blocage parental garde les appels et masque les exercices', (
    tester,
  ) async {
    final phone = _Phone();
    phone.state['time'] = {..._timeout, 'accessBlocked': true, 'earned': 60000};
    await phone.start(tester);
    expect(find.text('Accès bloqué'), findsOneWidget);
    expect(find.text('Time Out !'), findsNothing);
    expect(find.text('Bloquer l’accès'), findsNothing);
    expect(find.text('Rétablir l’accès à ce téléphone'), findsNothing);
    expect(find.text('Demander une application'), findsNothing);
    expect(find.textContaining('bonnes réponses'), findsNothing);
    expect(find.textContaining('ton bonus'), findsNothing);
    await _tap(tester, '0612345678');
    await _tap(tester, 'Appel d’urgence');
    expect(phone.actions.map((c) => c.method), ['call', 'emergency']);
    await _unlock(tester);
    expect(find.text('Rétablir l’accès à ce téléphone'), findsOneWidget);
    expect(find.textContaining('Le temps est aussi écoulé'), findsOneWidget);
    expect(find.text('Modifier le temps d’écran'), findsNothing);
    await _tap(tester, 'Rétablir l’accès à ce téléphone');
    expect(phone.actions.last.method, 'restoreAccess');
    expect(find.text('Rétablir l’accès à ce téléphone'), findsNothing);
    expect(find.text('Modifier le temps d’écran'), findsOneWidget);
    await tester.tap(find.byTooltip('Verrouiller'));
    await tester.pumpAndSettle();
    expect(find.text('Time Out !'), findsOneWidget);
    expect(find.text('4 / 5 bonnes réponses'), findsOneWidget);
  });

  testWidgets('La série en cours affiche son rang et les bonnes réponses', (
    tester,
  ) async {
    final phone = _Phone();
    phone.state['time'] = {
      ..._timeout,
      'questionsPerSeries': 20,
      'successes': 19,
      'completedSeries': 1,
      'seriesPerDay': 3,
      'earned': 420000,
      'questionNumber': 22,
      'questionCount': 22,
      'shared': true,
    };
    await phone.start(tester);
    expect(find.text('Série 2 sur 3'), findsOneWidget);
    expect(find.textContaining('sur cet appareil uniquement'), findsOneWidget);
    expect(find.text('19 / 20 bonnes réponses'), findsOneWidget);
    expect(find.text('Question 22 sur 22'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      19 / 20,
    );
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('La dernière série épuisée ne propose plus de questions', (
    tester,
  ) async {
    final phone = _Phone();
    phone.state['time'] = {
      ..._timeout,
      'exercise': null,
      'completedSeries': 3,
      'seriesPerDay': 3,
      'earned': 1260000,
    };
    await phone.start(tester);
    expect(find.textContaining('tous tes bonus'), findsOneWidget);
    expect(find.textContaining('bonnes réponses'), findsNothing);
  });

  testWidgets('Chaque erreur affiche la correction et ajoute une question', (
    tester,
  ) async {
    final phone = _Phone();
    phone.state['time'] = _timeout;
    await phone.start(tester);
    expect(find.text('Question 5 sur 5'), findsOneWidget);
    expect(find.text('Correction · +1 question'), findsNothing);
    phone.afterMistake = {
      ..._timeout,
      'questionNumber': 6,
      'questionCount': 6,
      'lastSolution': '17',
      'exercise': {
        'id': '123/5',
        'subject': 'Français',
        'input': 'text',
        'question': 'Complète le mot « éc_le ».',
      },
    };
    await _tap(tester, '14');
    expect(find.text('12 + 5 = ?'), findsNothing);
    expect(find.text('4 / 5 bonnes réponses'), findsOneWidget);
    expect(find.text('Question 6 sur 6'), findsOneWidget);
    expect(find.text('Correction · +1 question'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    expect(find.text('La bonne réponse était « 17 ».'), findsOneWidget);
    expect(find.text('Complète le mot « éc_le ».'), findsOneWidget);
    phone.afterMistake = {
      ..._timeout,
      'questionNumber': 7,
      'questionCount': 7,
      'lastSolution': 'école',
      'exercise': {
        'id': '123/6',
        'subject': 'Mathématiques',
        'question': 'X + 3 = 4',
        'input': 'number',
      },
    };
    await tester.enterText(find.byType(TextField), 'ecole');
    await _tap(tester, 'Valider');
    expect(phone.actions.last.arguments, {'id': '123/5', 'text': 'ecole'});
    expect(find.text('La bonne réponse était « 17 ».'), findsNothing);
    expect(find.text('La bonne réponse était « école ».'), findsOneWidget);
    expect(find.text('Question 7 sur 7'), findsOneWidget);
    expect(find.text('4 / 5 bonnes réponses'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '1');
    await _tap(tester, 'Valider');
    expect(phone.actions.last.arguments, {'id': '123/6', 'text': '1'});
    expect(find.text('Correction · +1 question'), findsNothing);
    expect(find.text('Bravo ! Tu as gagné 7 min.'), findsOneWidget);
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
      expect(find.text('Demander sur Google Play'), findsOneWidget);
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
      await tester.scrollUntilVisible(
        find.text('Recevoir une réponse'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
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
      expect(find.text('Demander sur Google Play'), findsOneWidget);
      await _tap(tester, 'Espace parent');
      await transition({
        ..._time,
        'shared': true,
        'locked': true,
        'checkingTime': true,
      });
      expect(find.byType(TextField), findsOneWidget);
      await transition(_timeout);
      expect(phone.loginVisibility, [true, false]);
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
      await _tap(tester, 'Enfants');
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
      expect(find.text('Gagner du temps'), findsNothing);
      await _tap(tester, 'Enregistrer');
      expect(phone.actions.last.arguments['bonus'], 0);
      await _tap(tester, 'Séries');
      await _tap(tester, 'Niveau et bonus');
      expect(find.text('Durée par jour'), findsNothing);
      expect(find.text('Numéros autorisés'), findsNothing);
      await _tap(tester, 'Gagner du temps');
      expect(find.text('10'), findsOneWidget);
      expect(find.text('20'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      await _tap(tester, 'CE2');
      await _tap(tester, '4ᵉ');
      await tester.enterText(find.byType(TextFormField).last, '9');
      await _tap(tester, 'Enregistrer');
      expect(phone.actions.last.method, 'setTime');
      expect(phone.actions.last.arguments, {
        'minutes': 45,
        'numbers': ['06 12 34 56 78', '+442079460000'],
        'bonus': 9,
        'questionsPerSeries': 20,
        'seriesPerDay': 1,
        'repeat': false,
        'level': 5,
      });
    },
  );

  testWidgets('Le parent vérifie la version de Familly MDM sur Android géré', (
    tester,
  ) async {
    final phone = _Phone()..availableVersion = '0.1.0 (11)';
    phone.state.addAll(_updates);
    phone.state['guarded'] = false;
    await phone.start(tester);
    expect(find.text(_checkUpdates), findsNothing);
    await _unlock(tester);
    await _tap(tester, 'Réglages');
    expect(find.textContaining('0.1.0 (10)'), findsOneWidget);
    expect(
      find.text('Vérification automatique toutes les heures.'),
      findsOneWidget,
    );
    expect(find.text('Familly MDM est à jour.'), findsNothing);
    await _tap(tester, _checkUpdates);
    expect(phone.actions.last.method, 'checkAppUpdate');
    expect(phone.actions.last.arguments, isNull);
    expect(find.text('Mise à jour disponible · 0.1.0 (11)'), findsOneWidget);
    expect(
      find.text('Dernière vérification le 25/12/2026 à 9 h 05.'),
      findsOneWidget,
    );
  });

  testWidgets('Le téléphone Android du parent peut réessayer après un échec', (
    tester,
  ) async {
    final phone = _Phone(owner: false, parent: true);
    phone.state.addAll(_updates);
    phone.state['appUpdate'] = {
      'checkedAt': DateTime(2026, 12, 24, 21, 30).millisecondsSinceEpoch,
      'failed': true,
      'availableVersion': '',
    };
    await phone.start(tester);
    await _unlock(tester, parent: true);
    await _tap(tester, 'Réglages');
    expect(
      find.text('Échec de la vérification le 24/12/2026 à 21 h 30.'),
      findsOneWidget,
    );
    await _tap(tester, _checkUpdates);
    expect(phone.actions.last.method, 'checkAppUpdate');
    expect(find.text('Familly MDM est à jour.'), findsOneWidget);
    expect(find.textContaining('Échec de la vérification'), findsNothing);
  });

  testWidgets('La vérification ignore un double appui et le résultat tardif', (
    tester,
  ) async {
    final pending = Completer<void>();
    final phone = _Phone()
      ..pendingCheck = pending.future
      ..availableVersion = '0.1.0 (11)';
    phone.state.addAll(_updates);
    phone.state['guarded'] = false;
    await phone.start(tester);
    await _unlock(tester);
    await _tap(tester, 'Réglages');
    final button = find.text(_checkUpdates);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.text('Vérification en cours…')));
    await tester.pump();
    expect(
      phone.actions.where((a) => a.method == 'checkAppUpdate'),
      hasLength(1),
    );
    _backgroundAndResume(tester, phone);
    await tester.pump();
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text(_checkUpdates), findsNothing);
    expect(find.textContaining('0.1.0 (11)'), findsNothing);
    expect(find.text('Mon espace'), findsOneWidget);
    expect(find.text('Demander sur Google Play'), findsNothing);
  });

  testWidgets('Le parent retrouve le résultat après une reconnexion rapide', (
    tester,
  ) async {
    final pending = Completer<void>();
    final phone = _Phone(owner: false, parent: true)
      ..pendingCheck = pending.future;
    phone.state.addAll(_updates);
    await phone.start(tester);
    await _unlock(tester, parent: true);
    await _tap(tester, 'Réglages');
    await tester.tap(find.text(_checkUpdates));
    await tester.pump();
    _backgroundAndResume(tester, phone);
    await tester.pumpAndSettle();
    await _unlock(tester, parent: true);
    await tester.tap(find.text('Réglages'));
    await tester.pump();
    expect(find.text('Vérification en cours…'), findsOneWidget);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Familly MDM est à jour.'), findsOneWidget);
  });

  testWidgets('Le parent voit la base active et relance une vérification', (
    tester,
  ) async {
    final phone = _Phone();
    phone.state['time'] = _time;
    phone.state['catalog'] = {
      ..._catalog,
      'failed': true,
      'checkedAt': DateTime(2026, 12, 24, 21, 30).millisecondsSinceEpoch,
    };
    await phone.start(tester);
    expect(find.text('Base d’exercices'), findsNothing);
    await _unlock(tester);
    await _tap(tester, 'Séries');
    expect(find.text('Base d’exercices'), findsOneWidget);
    expect(find.text('15 600 exercices par niveau'), findsOneWidget);
    expect(find.text('Intégrée à l’application · version 1'), findsOneWidget);
    expect(
      find.text('Échec de la vérification le 24/12/2026 à 21 h 30.'),
      findsOneWidget,
    );
    await tester.ensureVisible(
      find.byTooltip('Actualiser la base d’exercices'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actualiser la base d’exercices'));
    await tester.pumpAndSettle();
    expect(phone.actions.last.method, 'refreshCatalog');
    expect(phone.actions.last.arguments, isNull);
    expect(find.text('Exercices mis à jour.'), findsOneWidget);
    expect(find.text('Serveur MDM · version 2'), findsOneWidget);
    expect(
      find.text('Dernière vérification le 25/12/2026 à 9 h 05.'),
      findsOneWidget,
    );
    expect(find.textContaining('Échec de la vérification'), findsNothing);
    await tester.tap(find.byTooltip('Verrouiller'));
    await tester.pumpAndSettle();
    expect(find.text('Serveur MDM · version 2'), findsNothing);
    expect(find.text('Exercices mis à jour.'), findsNothing);
  });

  testWidgets('La base intégrée reste visible sans serveur MDM', (
    tester,
  ) async {
    final phone = _Phone();
    phone.state['time'] = _time;
    phone.state['catalog'] = {..._catalog, 'available': false};
    await phone.start(tester);
    await _unlock(tester);
    await _tap(tester, 'Séries');
    expect(find.text('Intégrée à l’application · version 1'), findsOneWidget);
    expect(find.text('Jamais vérifiée.'), findsOneWidget);
    expect(find.text('Aucun serveur MDM configuré.'), findsOneWidget);
    expect(find.byTooltip('Actualiser la base d’exercices'), findsNothing);
    expect(find.text(_checkUpdates), findsNothing);
  });

  testWidgets('Une actualisation tardive reste invisible après verrouillage', (
    tester,
  ) async {
    final phone = _Phone();
    phone.state['time'] = _time;
    phone.state['catalog'] = _catalog;
    await phone.start(tester);
    await _unlock(tester);
    await _tap(tester, 'Séries');
    final pending = Completer<String>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      (call) =>
          call.method == 'refreshCatalog' ? pending.future : phone.handle(call),
    );
    await tester.ensureVisible(
      find.byTooltip('Actualiser la base d’exercices'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actualiser la base d’exercices'));
    await tester.pump();
    _backgroundAndResume(tester, phone);
    await tester.pump();
    pending.complete('Exercices mis à jour.');
    await tester.pumpAndSettle();
    expect(find.text('Base d’exercices'), findsNothing);
    expect(find.text('Exercices mis à jour.'), findsNothing);
    expect(find.text('Demander sur Google Play'), findsOneWidget);
  });

  testWidgets(
    'Familly Parent ouvre directement le compte parent et garde ce rôle',
    (tester) async {
      final phone = _Phone(configured: false, owner: false);
      phone.state['parentOnly'] = true;
      await phone.start(tester);
      expect(find.text('Familly Parent'), findsOneWidget);
      expect(find.text('À qui est ce téléphone ?'), findsNothing);
      expect(find.text('Enfant'), findsNothing);
      expect(find.text('Nettoyer ce téléphone'), findsNothing);
      await _create(tester);
      expect(phone.actions.single.arguments, {
        'password': _password,
        'parent': true,
      });
      expect(find.text('Associer un téléphone'), findsOneWidget);
      await _tap(tester, 'Réglages');
      expect(find.text('Passer en mode Enfant'), findsNothing);
      expect(find.text('Ce téléphone'), findsNothing);
    },
  );

  testWidgets('Le mode parent est accessible sur un téléphone non géré', (
    tester,
  ) async {
    final phone = _Phone(configured: false, owner: false);
    await phone.start(tester);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Créer le compte'), findsNothing);
    await _tap(tester, 'Parent');
    await tester.enterText(find.byType(TextField).first, _password);
    _backgroundAndResume(tester, phone);
    await tester.pumpAndSettle();
    expect(find.textContaining('Mode Parent'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
    await _create(tester);
    expect(phone.actions.single.method, 'create');
    expect(phone.actions.single.arguments, {
      'password': _password,
      'parent': true,
    });
    expect(find.text('Demander une application'), findsNothing);
    expect(find.text('Associer un téléphone'), findsOneWidget);
    _backgroundAndResume(tester, phone);
    await tester.pumpAndSettle();
    expect(find.text('Déverrouiller'), findsOneWidget);
    expect(find.text('Demander une application'), findsNothing);
  });

  testWidgets('Enfant reste un choix explicite sur un Android non géré', (
    tester,
  ) async {
    final phone = _Phone(configured: false, owner: false);
    await phone.start(tester);
    await _tap(tester, 'Parent');
    await _tap(tester, 'Enfant');
    expect(find.textContaining('Mode limité'), findsOneWidget);
    await _create(tester);
    expect(phone.actions.single.arguments, {
      'password': _password,
      'parent': false,
    });
    _backgroundAndResume(tester, phone);
    await tester.pumpAndSettle();
    expect(find.text('Demander sur Google Play'), findsOneWidget);
  });

  testWidgets(
    'Le parent corrige le rôle après une mise à jour sans recréer son compte',
    (tester) async {
      final phone = _Phone(owner: false);
      await phone.start(tester);
      expect(find.text('Demander sur Google Play'), findsOneWidget);
      expect(find.text('Passer en mode Parent'), findsNothing);
      await _unlock(tester);
      await _tap(tester, 'Réglages');
      await _tap(tester, 'Passer en mode Parent');
      await _tap(tester, 'Annuler');
      expect(phone.actions.single.method, 'unlock');
      await _tap(tester, 'Passer en mode Parent');
      await _tap(tester, 'Confirmer');
      expect(phone.actions.last.method, 'switchToParent');
      expect(find.text('Associer un téléphone'), findsOneWidget);
      expect(find.text('Téléphones'), findsOneWidget);
      expect(find.text('Applications'), findsNothing);
      _backgroundAndResume(tester, phone);
      await tester.pumpAndSettle();
      expect(find.text('Demander une application'), findsNothing);
      await _unlock(tester, parent: true);
      expect(find.text('Associer un téléphone'), findsOneWidget);
      await _tap(tester, 'Réglages');
      expect(find.text('Passer en mode Parent'), findsNothing);
    },
  );

  testWidgets('Même choix du rôle sur iPhone et Android non géré', (
    tester,
  ) async {
    List<String?> labels() => tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .toList();
    await _Phone(owner: false, configured: false).start(tester);
    final android = labels();
    expect(android, containsAll(['Familly MDM', 'Enfant', 'Parent']));
    await tester.pumpWidget(const SizedBox.shrink());
    await _Phone.iphone(configured: false).start(tester);
    expect(labels(), android);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('Un iPhone enfant envoie une fiche et ouvre l’accord reçu', (
    tester,
  ) async {
    final phone = _Phone.iphone(configured: false);
    await phone.start(tester);
    await _tap(tester, 'Enfant');
    await _create(tester);
    expect(phone.actions.single.arguments, {
      'password': _password,
      'parent': false,
    });
    expect(find.text('Applications'), findsOneWidget);
    await _tap(tester, 'Réglages');
    expect(find.text('Code d’association'), findsOneWidget);
    expect(find.text('Passer en mode Parent'), findsOneWidget);
    await tester.tap(find.byTooltip('Verrouiller'));
    await tester.pumpAndSettle();
    expect(find.text('Partager mon écran'), findsNothing);
    expect(find.textContaining('APK'), findsNothing);
    await _tap(tester, 'Demander une application');
    const url = 'https://apps.apple.com/fr/app/dessin/id12345678';
    await tester.enterText(find.byType(TextField), url);
    await _tap(tester, 'Demander');
    expect(phone.actions.last.method, 'requestAppStore');
    expect(phone.actions.last.arguments, {'link': url});
    expect(find.text('Identifiant App Store'), findsOneWidget);
    expect(find.text('Installer'), findsNothing);
    phone.state['requests'] = [
      {
        ..._request,
        'source': 'appstore',
        'packageName': '12345678',
        'status': 'approved',
      },
    ];
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('requestsChanged'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    await _tap(tester, 'Installer');
    expect(phone.actions.last.method, 'openAppStore');
    expect(phone.actions.last.arguments, {'id': _request['id']});
  });

  testWidgets('Un parent existant sans association peut changer de rôle', (
    tester,
  ) async {
    final phone = _Phone.iphone();
    phone.state['admin'] = true;
    await phone.start(tester);
    await _tap(tester, 'Réglages');
    await _tap(tester, 'Passer en mode Enfant');
    await _tap(tester, 'Confirmer');
    expect(phone.actions.last.method, 'switchToChild');
    expect(find.text('Applications'), findsOneWidget);
  });

  for (final ios in [true, false]) {
    testWidgets(
      'Le parent ${ios ? 'iOS' : 'Android'} reçoit une demande App Store',
      (tester) async {
        final phone = _Phone(owner: false, parent: true, ios: ios);
        phone.state['admin'] = true;
        phone.state['children'] = [
          {..._child, 'platform': 'ios'},
        ];
        phone.state['requests'] = [
          {
            ..._request,
            'channel': _child['channel'],
            'child': _child['name'],
            'source': 'appstore',
            'packageName': '12345678',
          },
        ];
        await phone.start(tester);
        expect(find.text('Vérifier la fiche App Store'), findsOneWidget);
        expect(find.text('Empreintes SHA-256'), findsNothing);
        expect(find.text('Bloquer'), findsNothing);
        await _tap(tester, 'Téléphones');
        expect(find.textContaining('iPhone · Mode limité'), findsOneWidget);
        expect(find.text('Voir l’écran'), findsNothing);
        await _tap(tester, 'Demandes');
        await _tap(tester, 'Autoriser');
        expect(
          find.textContaining('Le téléchargement se fait dans l’App Store'),
          findsOneWidget,
        );
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Autoriser'),
          ),
        );
        await tester.pumpAndSettle();
        expect(phone.actions.last.method, 'respond');
        expect(phone.actions.last.arguments['approve'], isTrue);
      },
    );
  }

  testWidgets('L’iPhone choisit le mode Parent et associe Android', (
    tester,
  ) async {
    final phone = _Phone.iphone(configured: false);
    await phone.start(tester);
    expect(find.text('À qui est ce téléphone ?'), findsOneWidget);
    expect(find.text('Enfant'), findsOneWidget);
    expect(find.text('Nettoyer ce téléphone'), findsNothing);
    await _tap(tester, 'Parent');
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
    expect(find.text(_checkUpdates), findsNothing);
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
    expect(find.text('Demande Google Play'), findsOneWidget);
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
    phone.state['requests'] = [_request];
    _backgroundAndResume(tester, phone);
    await tester.pumpAndSettle();
    expect(find.text('Demande Google Play'), findsOneWidget);
    expect(find.text('En attente'), findsWidgets);
    expect(find.text('Refuser'), findsNothing);
    expect(find.text('Autoriser'), findsNothing);
    expect(find.text('Réglages'), findsNothing);
    expect(phone.actions, isEmpty);
  });

  testWidgets('La saisie du parent suspend le compteur jusqu’à l’annulation', (
    tester,
  ) async {
    final phone = _Phone()..state['time'] = _time;
    await phone.start(tester);
    await _tap(tester, 'Espace parent');
    expect(phone.loginVisibility, [true]);
    await tester.pump(const Duration(minutes: 2));
    await tester.enterText(find.byType(TextField), 'mot de passe erroné');
    await _tap(tester, 'Déverrouiller');
    expect(phone.loginVisibility, [true]);
    expect(phone.state['admin'], isFalse);
    expect(phone.actions.single.method, 'unlock');
    await _tap(tester, 'Annuler');
    expect(phone.actions.last.method, 'lock');
    expect(find.text('Ton temps restant'), findsOneWidget);
    await _tap(tester, 'Espace parent');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(phone.loginVisibility, [true, true]);
    expect(phone.actions.map((action) => action.method), [
      'unlock',
      'lock',
      'lock',
    ]);
    expect(find.text('Ton temps restant'), findsOneWidget);
  });

  testWidgets('Une pause du temps partagé conserve la saisie du parent', (
    tester,
  ) async {
    final phone = _Phone()..state['time'] = {..._time, 'shared': true};
    await phone.start(tester);
    await _tap(tester, 'Espace parent');
    await tester.enterText(find.byType(TextField), _password);
    final paused = {
      ..._time,
      'locked': true,
      'shared': true,
      'checkingTime': true,
    };
    phone.state['time'] = paused;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('timeChanged', paused),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(phone.loginVisibility, [true]);
    await _tap(tester, 'Déverrouiller');
    expect(phone.state['admin'], isTrue);
    expect(phone.actions.single.method, 'unlock');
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
    expect(find.text('Autoriser cette application ?'), findsOneWidget);
    expect(phone.actions, hasLength(1));
    // MainActivity.onPause closes the native session while a dialog is open.
    _backgroundAndResume(tester, phone);
    await tester.pumpAndSettle();
    expect(find.text('Autoriser cette application ?'), findsNothing);
    expect(find.text('Autoriser'), findsNothing);
    expect(find.text('Refuser'), findsNothing);
    expect(find.text('Demander sur Google Play'), findsOneWidget);
  });

  testWidgets('Une décision doit être confirmée et viser la bonne fiche', (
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
    expect(find.text('Demander sur Google Play'), findsOneWidget);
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
