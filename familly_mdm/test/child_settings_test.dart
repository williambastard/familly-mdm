import 'dart:async';

import 'package:familly_mdm/main.dart';
import 'package:familly_mdm/screen_time.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _time = {
  'minutes': 47,
  'numbers': ['0123456789'],
  'level': 2,
  'bonus': 9,
  'questionsPerSeries': 14,
  'seriesPerDay': 3,
  'repeat': false,
};
const _settings = {'time': _time, 'protected': true};
const _protection = 'Contrôler les installations';

void main() {
  late List<MethodCall> calls;
  late Map<String, Object> child;
  late List<Map<String, Object>> children;
  late Future<void> Function() refresh;

  Future<void> start(
    WidgetTester tester, {
    bool cached = false,
    bool relay = true,
    bool iphone = true,
    Map<String, Object>? profiles,
    Map<String, Object>? bobSettings,
  }) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    child = {
      'channel': 'alice',
      'name': 'Alice',
      'settings': cached ? {..._settings, 'profiles': ?profiles} : {},
    };
    children = [
      child,
      {
        'channel': 'bob',
        'name': 'Bob',
        'settings':
            bobSettings ??
            {
              'protected': false,
              'time': {..._time, 'minutes': 15},
            },
      },
    ];
    calls = [];
    var admin = true;
    refresh = () async {
      child['settings'] = _settings;
    };
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'state') {
        return {
          'configured': true,
          'admin': admin,
          'parent': true,
          'ios': iphone,
          'relay': relay,
          'server': 'https://relay.example',
          'children': admin ? children : [],
        };
      }
      calls.add(call);
      switch (call.method) {
        case 'sync':
          if (call.arguments != null) await refresh();
        case 'setChildSettings':
        case 'resetChildTime':
          break;
        case 'lock':
          admin = false;
        default:
          fail('Commande inattendue ${call.method}');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Téléphones'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).first;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('Un parent Android réinitialise uniquement le téléphone choisi', (
    tester,
  ) async {
    await start(
      tester,
      cached: true,
      iphone: false,
      profiles: {'revision': 'v1', 'canResetTime': true, 'children': []},
    );
    expect(find.text('Réinitialiser le compteur'), findsOneWidget);
    await tap(tester, 'Réinitialiser le compteur');
    expect(find.textContaining('47 min du jour'), findsOneWidget);
    await tap(tester, 'Réinitialiser');
    expect(calls.single.method, 'resetChildTime');
    expect(calls.single.arguments, {
      'channel': 'alice',
      'revision': 'v1',
      'slot': 0,
    });
  });

  testWidgets('Le parent choisit un seul profil avant de rendre son quota', (
    tester,
  ) async {
    await start(
      tester,
      cached: true,
      profiles: {
        'revision': 'v2',
        'canResetTime': true,
        'children': [
          {'name': 'Léa'},
          {'name': 'Max', 'minutes': 25},
        ],
      },
    );
    await tap(tester, 'Réinitialiser le compteur d’un profil');
    final button = find.widgetWithText(FilledButton, 'Réinitialiser');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tap(tester, 'Profil enfant');
    await tester.tap(find.text('Max').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Max reviendra à 25 min'), findsOneWidget);
    await tap(tester, 'Réinitialiser');
    expect(calls.single.method, 'resetChildTime');
    expect(calls.single.arguments, {
      'channel': 'alice',
      'revision': 'v2',
      'slot': 2,
    });
  });

  testWidgets(
    'Sur iPhone, le premier toucher récupère le bon profil et ouvre le formulaire',
    (tester) async {
      await start(tester);
      refresh = () async {
        child['settings'] = _settings;
        children = children.reversed.toList();
      };
      await tap(tester, 'Temps d’écran');
      expect(calls.single.method, 'sync');
      expect(calls.single.arguments, {
        'channel': 'alice',
        'settingsOnly': true,
      });
      expect(
        tester.widget<TimeSettings>(find.byType(TimeSettings)).time,
        _time,
      );
      await tester.enterText(find.byType(TextFormField).first, '52');
      await tap(tester, 'Enregistrer');
      await tap(tester, 'Appliquer');
      expect(calls[1].method, 'setChildSettings');
      expect(calls[1].arguments, {
        'channels': ['alice'],
        'settings': {..._time, 'minutes': 52, 'protected': true},
      });
    },
  );

  testWidgets('Les deux limites sont validées avant tout envoi à l’enfant', (
    tester,
  ) async {
    await start(tester, cached: true, iphone: false);
    await tap(tester, 'Séries');
    await tap(tester, 'Alice');
    expect(find.text('Durée par jour'), findsNothing);
    final questions = find.widgetWithText(TextFormField, 'Questions par série');
    final series = find.widgetWithText(TextFormField, 'Séries bonus par jour');
    await tester.enterText(questions, '0');
    await tester.enterText(series, '1000');
    await tap(tester, 'Enregistrer');
    expect(find.text('De 1 à 999'), findsNWidgets(2));
    expect(calls, isEmpty);
    await tester.enterText(questions, '8');
    await tester.enterText(series, '2');
    await tap(tester, 'Enregistrer');
    await tap(tester, 'Appliquer');
    final update = calls.singleWhere((c) => c.method == 'setChildSettings');
    expect(update.arguments, {
      'channels': ['alice'],
      'settings': {
        ..._time,
        'questionsPerSeries': 8,
        'seriesPerDay': 2,
        'protected': true,
      },
    });
  });

  testWidgets(
    'Les séries partagées conservent les autres réglages de chaque appareil',
    (tester) async {
      await start(tester, cached: true);
      await tap(tester, 'Séries');
      await tap(tester, 'Alice');
      await tap(tester, 'Séries illimitées');
      await tap(tester, 'Enregistrer');
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Bob'));
      await tester.pumpAndSettle();
      await tap(tester, 'Appliquer');
      final sends = calls.where((c) => c.method == 'setChildSettings').toList();
      expect(sends, hasLength(2));
      for (final (index, send) in sends.indexed) {
        final values = send.arguments['settings'];
        expect(send.arguments['channels'], [index == 0 ? 'alice' : 'bob']);
        expect(values['protected'], index == 0);
        expect(values['minutes'], index == 0 ? 47 : 15);
        expect(values['repeat'], isTrue);
        expect(values.containsKey('seriesPerDay'), isFalse);
      }
    },
  );

  testWidgets(
    'La durée partagée préserve le niveau et les bonus de chaque appareil',
    (tester) async {
      await start(
        tester,
        cached: true,
        iphone: false,
        bobSettings: {
          'protected': false,
          'time': {..._time, 'level': 5, 'bonus': 0, 'questionsPerSeries': 6},
        },
      );
      await tap(tester, 'Temps d’écran');
      expect(find.text('Niveau'), findsNothing);
      await tester.enterText(find.byType(TextFormField).first, '52');
      await tap(tester, 'Enregistrer');
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Bob'));
      await tester.pumpAndSettle();
      await tap(tester, 'Appliquer');
      final sends = calls.where((c) => c.method == 'setChildSettings').toList();
      expect(sends, hasLength(2));
      expect(sends.first.arguments['settings'], {
        ..._time,
        'minutes': 52,
        'protected': true,
      });
      expect(sends.last.arguments['settings'], {
        ..._time,
        'minutes': 52,
        'level': 5,
        'bonus': 0,
        'questionsPerSeries': 6,
        'protected': false,
      });
    },
  );

  testWidgets('Le parent peut annuler avant tout envoi si un profil manque', (
    tester,
  ) async {
    await start(tester, cached: true, bobSettings: {});
    await tap(tester, 'Séries');
    await tap(tester, 'Alice');
    await tap(tester, 'Enregistrer');
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bob'));
    await tester.pumpAndSettle();
    await tap(tester, 'Appliquer');
    expect(find.text('Réglages indisponibles pour Bob'), findsOneWidget);
    await tap(tester, 'Annuler');
    expect(calls.single.method, 'sync');
    expect(calls.single.arguments['channel'], 'bob');
  });

  testWidgets('Un ancien profil illimité peut recevoir un plafond quotidien', (
    tester,
  ) async {
    await start(tester);
    refresh = () async {
      final time = Map<String, Object>.from(_time)
        ..remove('questionsPerSeries')
        ..remove('seriesPerDay')
        ..['repeat'] = true;
      child['settings'] = {'time': time, 'protected': true};
    };
    await tap(tester, 'Séries');
    await tap(tester, 'Alice');
    expect(find.text('Durée par jour'), findsNothing);
    expect(find.text('20'), findsOneWidget);
    expect(find.text('Séries bonus par jour'), findsNothing);
    await tap(tester, 'Séries illimitées');
    expect(find.text('Séries bonus par jour'), findsOneWidget);
    await tap(tester, 'Enregistrer');
    await tap(tester, 'Appliquer');
    final update = calls.singleWhere((c) => c.method == 'setChildSettings');
    expect(update.arguments['settings'], {
      ..._time,
      'questionsPerSeries': 20,
      'seriesPerDay': 1,
      'protected': true,
    });
  });

  testWidgets(
    'La protection inconnue est vérifiée avant confirmation et conserve les limites',
    (tester) async {
      await start(tester);
      await tap(tester, _protection);
      expect(calls.single.arguments, {
        'channel': 'alice',
        'settingsOnly': true,
      });
      expect(find.text('Désactiver la protection ?'), findsOneWidget);
      await tap(tester, 'Désactiver');
      expect(calls[1].method, 'setChildSettings');
      expect(calls[1].arguments, {
        'channels': ['alice'],
        'settings': {..._time, 'protected': false},
      });
    },
  );

  testWidgets(
    'Un profil incomplet ne déclenche aucun envoi et le parent peut réessayer',
    (tester) async {
      await start(tester);
      refresh = () async {
        child['settings'] = {
          'time': {'minutes': 10},
        };
      };
      await tap(tester, _protection);
      expect(find.textContaining('Relais familial'), findsOneWidget);
      expect(find.textContaining('https://relay.example'), findsOneWidget);
      expect(find.textContaining('mode limité'), findsOneWidget);
      refresh = () async {
        child['settings'] = {..._settings, 'protected': false};
      };
      await tap(tester, 'Réessayer');
      expect(find.text('Activer la protection ?'), findsOneWidget);
      await tap(tester, 'Annuler');
      expect(calls.map((call) => call.method), ['sync', 'sync']);
    },
  );

  testWidgets('Un profil disponible évite tout aller-retour préalable', (
    tester,
  ) async {
    await start(tester, cached: true);
    await tap(tester, 'Temps d’écran');
    expect(find.byType(TimeSettings), findsOneWidget);
    await tap(tester, 'Annuler');
    await tap(tester, _protection);
    await tap(tester, 'Annuler');
    expect(calls, isEmpty);
  });

  testWidgets(
    'Une erreur de relais reste visible et ne déclenche aucune modification',
    (tester) async {
      await start(tester);
      refresh = () async => throw PlatformException(
        code: 'offline',
        message: 'Relais hors ligne.',
      );
      await tap(tester, 'Temps d’écran');
      expect(find.text('Relais hors ligne.'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(calls.single.method, 'sync');
    },
  );

  testWidgets('Aucune commande sans relais', (tester) async {
    await start(tester, relay: false);
    await tap(tester, _protection);
    expect(
      find.text(
        'Configurez le relais familial dans Réglages sur les deux appareils.',
      ),
      findsOneWidget,
    );
    expect(calls, isEmpty);
  });

  testWidgets('Une réponse après verrouillage ne rouvre aucun réglage', (
    tester,
  ) async {
    await start(tester);
    final waiting = Completer<void>();
    refresh = () async {
      await waiting.future;
      child['settings'] = _settings;
    };
    await tester.tap(find.text('Temps d’écran').first);
    await tester.pump();
    await tester.tap(find.byTooltip('Verrouiller'));
    await tester.pump();
    waiting.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Déverrouiller'), findsOneWidget);
    expect(calls.map((call) => call.method), ['sync', 'lock']);
  });

  testWidgets(
    'Un téléphone retiré pendant le chargement ne peut plus être modifié',
    (tester) async {
      await start(tester, iphone: false);
      refresh = () async {
        children.remove(child);
      };
      await tap(tester, 'Temps d’écran');
      expect(calls.single.arguments, {'channel': 'alice'});
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Alice'), findsNothing);
    },
  );
}
