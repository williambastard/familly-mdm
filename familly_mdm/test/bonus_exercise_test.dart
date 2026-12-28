import 'package:familly_mdm/bonus_exercise.dart';
import 'package:familly_mdm/components.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _reading = MethodChannel('org.familly.mdm/reading');
const _story = {
  'story': 'Lina lit un livre.',
  'read': 0,
  'question': 'Que lit Lina ?',
  'choices': ['Un livre', 'Un texte', 'Un album', 'Une carte'],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final answers = <Map<String, Object>>[];

  setUp(answers.clear);
  tearDown(() => messenger.setMockMethodCallHandler(_reading, null));

  Future<void> show(
    WidgetTester tester,
    Map<String, Object> values, {
    String id = '1',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: familyTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 310,
              child: BonusExercise(
                key: ValueKey(id),
                exercise: {
                  'id': id,
                  'question': 'Écris le mot entier.',
                  'tip': 'Relis la phrase.',
                  'memory': 'Pense à la famille du mot.',
                  ...values,
                },
                onAnswer: (turn, result) =>
                    answers.add({'id': turn, ...result}),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> progress(
    WidgetTester tester,
    int read,
    String status, {
    String id = '1',
  }) async {
    await messenger.handlePlatformMessage(
      _reading.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('progress', {'id': id, 'read': read, 'status': status}),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Aide, saisie accentuée et remise à zéro au changement de question',
    (tester) async {
      await show(tester, {'input': 'text'});
      expect(find.text('Relis la phrase.'), findsNothing);
      await tester.tap(find.text('Un coup de pouce'));
      await tester.pumpAndSettle();
      expect(find.text('Relis la phrase.'), findsOneWidget);
      expect(find.text('Pense à la famille du mot.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  élève  ');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Valider'));
      await tester.tap(find.text('Valider'));
      expect(answers.single, {'id': '1', 'text': 'élève'});
      await show(tester, {'input': 'number', 'question': 'X + 3 = 4'}, id: '2');
      expect(find.text('Relis la phrase.'), findsNothing);
      expect(find.text('Valeur de X'), findsOneWidget);
      await tester.tap(find.text('Valider'));
      expect(answers, hasLength(1));
      await tester.enterText(find.byType(TextField), '-12');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      expect(answers.last, {'id': '2', 'text': '-12'});
    },
  );

  testWidgets('Lecture en vert puis question de compréhension', (tester) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(_reading, (call) async {
      calls.add(call.method);
      return call.method == 'permission' ? true : null;
    });
    await show(tester, _story);
    expect(calls, isEmpty);
    expect(find.text('Que lit Lina ?'), findsNothing);
    await tester.tap(find.text('Lire à voix haute'));
    await tester.pumpAndSettle();
    expect(calls, ['permission', 'start']);
    await progress(tester, 4, 'done', id: 'old');
    expect(find.text('0 / 4 mots lus'), findsOneWidget);
    await progress(tester, 2, 'listening');
    expect(find.text('2 / 4 mots lus'), findsOneWidget);
    expect(find.text('Que lit Lina ?'), findsNothing);
    final text = tester.widget<Text>(
      find.byWidgetPredicate(
        (w) => w is Text && w.textSpan?.toPlainText() == 'Lina lit un livre.',
      ),
    );
    final spans = (text.textSpan! as TextSpan).children!;
    expect(spans[0].style!.color, const Color(0xff126342));
    expect(spans[1].style!.color, const Color(0xff126342));
    expect(spans[2].style!.decoration, TextDecoration.underline);
    await progress(tester, 4, 'done');
    expect(find.text('Que lit Lina ?'), findsOneWidget);
    await tester.ensureVisible(find.text('Un livre'));
    await tester.tap(find.text('Un livre'));
    expect(answers.single, {'id': '1', 'choice': 0});
  });

  testWidgets('La lecture peut démarrer après un premier refus du micro', (
    tester,
  ) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(_reading, (call) async {
      calls.add(call.method);
      return call.method == 'permission' ? calls.length > 1 : null;
    });
    await show(tester, _story);
    await tester.tap(find.text('Lire à voix haute'));
    await tester.pumpAndSettle();
    expect(calls, ['permission']);
    expect(find.textContaining('Micro non autorisé'), findsOneWidget);
    await tester.tap(find.text('Lire à voix haute'));
    await tester.pumpAndSettle();
    expect(calls, ['permission', 'permission', 'start']);
    await progress(tester, 1, 'listening');
    await tester.tap(find.text('Pause'));
    await progress(tester, 1, 'paused');
    expect(calls.last, 'stop');
    expect(find.text('1 / 4 mots lus'), findsOneWidget);
    expect(answers, isEmpty);
  });

  testWidgets(
    'Pas de micro sans autorisation et passage explicite sans étoile',
    (tester) async {
      messenger.setMockMethodCallHandler(_reading, (call) async {
        expect(call.method, 'permission');
        return false;
      });
      await show(tester, _story);
      await tester.tap(find.text('Lire à voix haute'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Micro non autorisé'), findsOneWidget);
      expect(find.text('Que lit Lina ?'), findsNothing);
      await tester.tap(find.text('Passer sans gagner d’étoile'));
      expect(answers.single, {'id': '1', 'skipReading': true});
    },
  );
}
