import 'package:familly_mdm/child_profiles.dart';
import 'package:familly_mdm/main.dart';
import 'package:familly_mdm/requests.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _apps = [
  {'label': 'Dessin', 'packageName': 'org.test.art', 'blocked': false},
  {'label': 'Jeu', 'packageName': 'org.test.game', 'blocked': true},
];
const _waiting = {
  'needsProfile': true,
  'locked': true,
  'minutes': 30,
  'remaining': 1800000,
  'earned': 0,
  'renewAt': 0,
  'level': 0,
  'bonus': 0,
  'repeat': false,
  'numbers': ['0123456789'],
  'filter': true,
};

void main() {
  late List<MethodCall> calls;
  late Map<String, Object> state;
  Future<void> start(WidgetTester tester, Map<String, Object> changes) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    state = {
      'configured': true,
      'owner': true,
      'guarded': true,
      'time': _waiting,
      ...changes,
    };
    calls = [];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'state') return state;
      calls.add(call);
      if (call.method == 'apps') return _apps;
      if (call.method == 'unlockProfile') {
        if (call.arguments['pin'] != '0123') {
          throw PlatformException(code: 'mdm', message: 'Code incorrect.');
        }
        state['time'] = {
          ..._waiting,
          'locked': false,
          'needsProfile': false,
          'profileName': 'Léa',
          'renewAt': 1900000000000,
        };
      }
      if (call.method == 'closeProfile') state['time'] = _waiting;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Un code valide ouvre le bon profil et la fermeture ramène au code',
    (tester) async {
      await start(tester, {});
      expect(find.text('Ton temps restant'), findsNothing);
      expect(find.text('Espace parent'), findsOneWidget);
      expect(find.text('Appel d’urgence'), findsOneWidget);
      expect(find.text('0123456789'), findsOneWidget);
      expect(find.text('Demander sur Google Play'), findsNothing);
      await tester.enterText(find.byType(TextFormField), '9999');
      await tap(tester, 'Déverrouiller');
      expect(find.text('Code incorrect.'), findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        isEmpty,
      );
      await tester.enterText(find.byType(TextFormField), '0123');
      await tap(tester, 'Déverrouiller');
      expect(calls.last.arguments, {'pin': '0123'});
      expect(find.text('Léa'), findsOneWidget);
      expect(find.text('Ton temps restant'), findsOneWidget);
      await tap(tester, 'Fermer mon profil');
      expect(find.byType(ProfileUnlock), findsOneWidget);
      expect(find.text('Léa'), findsNothing);
    },
  );

  testWidgets('Le blocage du parent prime sur les codes', (tester) async {
    await start(tester, {
      'time': {..._waiting, 'accessBlocked': true},
    });
    expect(find.byType(ProfileUnlock), findsNothing);
    expect(find.text('Accès bloqué'), findsOneWidget);
    expect(find.text('Appel d’urgence'), findsOneWidget);
  });

  testWidgets(
    'Le parent choisit les applications de chaque enfant sur la tablette',
    (tester) async {
      await start(tester, {
        'admin': true,
        'time': {
          ..._waiting,
          'profiles': {'revision': 'v1', 'children': []},
        },
      });
      await tap(tester, 'Profils enfants');
      await tap(tester, 'Ajouter un enfant');
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Léa');
      await tester.enterText(fields.at(1), '0123');
      await tester.enterText(fields.at(2), '0124');
      await tap(tester, 'Valider');
      expect(find.text('Les codes sont différents'), findsOneWidget);
      await tester.enterText(fields.at(2), '0123');
      await tester.enterText(fields.at(3), '18');
      await tap(tester, 'Dessin');
      expect(
        tester
            .widget<CheckboxListTile>(find.byType(CheckboxListTile).last)
            .onChanged,
        isNull,
      );
      await tap(tester, 'Valider');
      await tap(tester, 'Enregistrer');
      final edit = calls.singleWhere((c) => c.method == 'setProfiles');
      expect(edit.arguments, {
        'revision': 'v1',
        'children': [
          {
            'name': 'Léa',
            'minutes': 18,
            'pin': '0123',
            'allowed': ['org.test.art'],
          },
        ],
      });
    },
  );

  testWidgets(
    'Sur iPhone le parent modifie une seule tablette sans renvoyer de code',
    (tester) async {
      await start(tester, {
        'parent': true,
        'admin': true,
        'owner': false,
        'ios': true,
        'relay': true,
        'children': [
          {
            'name': 'Tablette',
            'channel': 'tablet',
            'apps': _apps,
            'settings': {
              'time': _waiting,
              'protected': true,
              'profiles': {
                'revision': 'v2',
                'packages': ['org.test.art'],
                'children': [
                  {
                    'id': 'a',
                    'name': 'Léa',
                    'allowed': [0],
                  },
                ],
              },
            },
          },
        ],
      });
      await tap(tester, 'Téléphones');
      await tap(tester, 'Profils enfants');
      await tap(tester, 'Léa');
      await tester.enterText(find.byType(TextFormField).first, 'Lou');
      await tap(tester, 'Valider');
      await tap(tester, 'Enregistrer');
      final edit = calls.singleWhere((c) => c.method == 'setChildProfiles');
      expect(edit.arguments, {
        'channel': 'tablet',
        'profiles': {
          'revision': 'v2',
          'packages': ['org.test.art'],
          'children': [
            {
              'name': 'Lou',
              'id': 'a',
              'allowed': [0],
            },
          ],
        },
      });
    },
  );

  test('Deux enfants peuvent utiliser la même application', () {
    final compact = remoteProfiles('v', [
      {
        'name': 'A',
        'allowed': ['x', 'y'],
      },
      {
        'name': 'B',
        'allowed': ['y'],
      },
    ]);
    expect(compact['packages'], ['x', 'y']);
    expect(rows(compact['children'])[1]['allowed'], [1]);
  });
}
