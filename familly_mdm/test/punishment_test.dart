import 'package:familly_mdm/components.dart';
import 'package:familly_mdm/punishment.dart';
import 'package:familly_mdm/screen_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('15 minutes par défaut et 300 questions pour 5 heures', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(350, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: familyTheme(),
        home: const Scaffold(body: Text('Parent')),
      ),
    );
    final result = showDialog<int>(
      context: tester.element(find.text('Parent')),
      builder: (_) => const PunishmentDialog(name: 'Léa'),
    );
    await tester.pumpAndSettle();
    expect(find.text('15 questions au départ'), findsOneWidget);
    final start = find.widgetWithText(FilledButton, 'Lancer la punition');
    final minutes = find.byType(TextFormField).last;
    final hours = find.byType(TextFormField).first;
    await tester.enterText(minutes, '0');
    await tester.pump();
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    await tester.enterText(hours, '5');
    await tester.pump();
    expect(find.text('300 questions au départ'), findsOneWidget);
    await tester.enterText(minutes, '60');
    await tester.pump();
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    await tester.enterText(minutes, '0');
    await tester.pump();
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(await result, 300);
  });

  testWidgets(
    'Règles, exercice, appels et attente finale sans nouveau palier',
    (tester) async {
      tester.view.physicalSize = const Size(340, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final answers = <Map<String, Object>>[];
      var emergency = false;
      Future<void> show({bool waiting = false, bool blocked = false}) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: familyTheme(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: TimeOut(
                  {
                    'accessBlocked': blocked,
                    'filter': true,
                    'numbers': ['0102030405'],
                    'earned': 300000,
                    'level': 2,
                    'bonus': 0,
                    'punishment': {
                      'minutes': 15,
                      'answered': waiting ? 15 : 14,
                      'total': 15,
                      'elapsed': 899000,
                      'remaining': waiting ? 1000000 : 0,
                    },
                    if (!waiting)
                      'exercise': {
                        'id': 'turn',
                        'subject': 'Mathématiques',
                        'question': 'Combien font 2 + 3 ?',
                        'choices': ['4', '5', '6', '7'],
                      },
                  },
                  onAnswer: (id, value) => answers.add({'id': id, ...value}),
                  onEmergency: () => emergency = true,
                  onCall: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show();
      expect(find.text('Règles de la punition'), findsOneWidget);
      expect(find.text('Bonne réponse · −1 minute'), findsOneWidget);
      expect(find.text('Mauvaise réponse · +1 minute'), findsOneWidget);
      expect(find.textContaining('Toutes les 15 minutes'), findsOneWidget);
      expect(find.text('14 / 15 questions'), findsOneWidget);
      expect(find.textContaining('Temps écoulé'), findsOneWidget);
      expect(find.textContaining('Gagne '), findsNothing);
      expect(find.text('0102030405'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('14 / 25 questions'), findsOneWidget);
      await tester.ensureVisible(find.text('5'));
      await tester.tap(find.text('5'));
      expect(answers.single, {'id': 'turn', 'choice': 1});
      await show(waiting: true);
      await tester.pump(const Duration(minutes: 15));
      expect(find.text('15 / 15 questions'), findsOneWidget);
      expect(find.textContaining('Aucune question'), findsOneWidget);
      expect(find.textContaining('bonus'), findsNothing);
      expect(find.textContaining('Combien'), findsNothing);
      await tester.ensureVisible(find.text('Appel d’urgence'));
      await tester.tap(find.text('Appel d’urgence'));
      expect(emergency, isTrue);
      await show(blocked: true);
      expect(find.text('Accès bloqué'), findsOneWidget);
      expect(find.text('Mode punition'), findsNothing);
      expect(find.textContaining('Combien'), findsNothing);
    },
  );
}
