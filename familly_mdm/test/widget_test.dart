import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _password = 'une phrase familiale';
const _child = {'channel': 'abcdef0123456789abcdef0123456789', 'name': 'Alice'};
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
  _Phone({bool owner = true, bool configured = true, bool parent = false})
    : state = {
        'owner': owner,
        'guarded': owner,
        'debug': false,
        'configured': configured,
        'parent': parent,
        'admin': false,
        'linked': false,
        'relay': false,
        'server': '',
        'children': [],
        'requests': [],
      };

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
      case 'respond':
        return 'réponse chiffrée de test';
      default:
        fail('Appel Android inattendu (${call.method})');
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
    });
    expect(find.text('Applications'), findsWidgets);
  });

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
