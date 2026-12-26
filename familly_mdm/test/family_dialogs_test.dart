import 'package:familly_mdm/components.dart';
import 'package:familly_mdm/family_dialogs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<BuildContext> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(theme: familyTheme(), home: const Scaffold()),
  );
  return tester.element(find.byType(Scaffold));
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  const server = 'https://family.example';

  testWidgets('Un enfant doit saisir le code et ne peut pas créer la famille', (
    tester,
  ) async {
    final context = await _open(tester);
    final result = familySetupDialog(
      context,
      parent: false,
      create: true,
      existingChildren: 0,
      server: server,
      prepare: (_) async => null,
    );
    await tester.pumpAndSettle();
    expect(find.text('Créer un code Famille'), findsNothing);
    expect(find.text('Générer le code'), findsNothing);
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    await tester.enterText(find.byType(TextField).first, ' Téléphone ');
    final field = find.byType(TextField).last;
    await tester.enterText(field, 'o123-4567-89ab-cdef-ghjk');
    await _tap(tester, 'Rejoindre');
    expect(find.textContaining('20 caractères.'), findsOneWidget);
    await tester.enterText(field, 'aBcD efgh-jklm npqr-stuv');
    final code = tester.widget<TextField>(field);
    expect(code.obscureText, isTrue);
    expect(code.controller!.text, 'ABCD-EFGH-JKLM-NPQR-STUV');
    await _tap(tester, 'Rejoindre');
    expect(await result, (
      name: 'Téléphone',
      code: 'ABCDEFGHJKLMNPQRSTUV',
      server: server,
    ));
  });

  testWidgets('Création réservée au parent, partage annoncé et relais validé', (
    tester,
  ) async {
    final context = await _open(tester);
    final result = familySetupDialog(
      context,
      parent: true,
      existingChildren: 3,
      server: server,
      prepare: (_) async => null,
    );
    await tester.pumpAndSettle();
    expect(find.text('Code Famille'), findsOneWidget);
    expect(find.textContaining('valider votre accès'), findsOneWidget);
    await _tap(tester, 'Créer un code Famille');
    expect(find.text('Code Famille'), findsNothing);
    expect(find.textContaining('3 appareils'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Camille');
    await _tap(tester, 'Options avancées');
    final field = find.byType(TextField).last;
    expect(tester.widget<TextField>(field).controller!.text, server);
    await tester.enterText(field, 'http://family.example');
    await _tap(tester, 'Générer le code');
    expect(find.textContaining('Vérifiez l’adresse'), findsOneWidget);
    await tester.enterText(field, '$server/');
    await _tap(tester, 'Générer le code');
    expect(await result, (name: 'Camille', code: '', server: server));
  });

  testWidgets(
    'Les appareils sont présélectionnés et un déplacement est signalé',
    (tester) async {
      final context = await _open(tester);
      final result = familyGroupDialog(
        context,
        groupId: 'one',
        groups: {'one': 'Noé', 'two': 'Lou'},
        names: {'a': 'École', 'b': 'Tablette', 'c': 'Maison'},
        groupByChannel: {'a': 'one', 'b': 'two'},
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Noé',
      );
      expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .map((tile) => tile.value),
        [true, false, false],
      );
      await tester.enterText(find.byType(TextField), ' lOu ');
      await _tap(tester, 'Enregistrer');
      expect(find.text('Ce prénom est déjà utilisé.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), ' Noé ');
      await _tap(tester, 'Tablette');
      expect(find.textContaining('retiré du groupe de Lou'), findsOneWidget);
      await _tap(tester, 'Enregistrer');
      final group = await result;
      expect(group?.name, 'Noé');
      expect(group?.channels, {'a', 'b'});
    },
  );

  testWidgets('Un enfant peut être créé avant de lui attribuer un appareil', (
    tester,
  ) async {
    final context = await _open(tester);
    final result = familyGroupDialog(
      context,
      groups: {},
      names: {},
      groupByChannel: {},
    );
    await tester.pumpAndSettle();
    await _tap(tester, 'Créer');
    expect(find.textContaining('40 caractères'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Lou');
    await _tap(tester, 'Créer');
    final group = await result;
    expect(group?.name, 'Lou');
    expect(group?.channels, isEmpty);
  });
}
