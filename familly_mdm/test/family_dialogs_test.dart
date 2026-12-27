import 'dart:convert';

import 'package:familly_mdm/family.dart';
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

  const phone = 'be45cb2605bf36bebde684841a28f0fd';
  const tablet = 'fc2e2c73072bfa2bda03ff9307472deb';
  FamilyRoster roster() => FamilyRoster.read(1, {
    'parents': {'0' * 32: 'Parent'},
    'groups': <String, dynamic>{},
    'assignments': {},
    'devices': [
      {
        'name': 'École',
        'channel': phone,
        'platform': 'android',
        'code': '0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45',
      },
      {
        'name': 'Tablette',
        'channel': tablet,
        'platform': 'android',
        'code': '1011-1213-1415-1617-1819-1a1b-1c1d-1e1f-fc2e',
      },
    ],
  });
  final louCode = base64.encode(List.filled(32, 1));
  final noeCode = base64.encode(List.filled(32, 2));

  test(
    'Un ancien profil garde ses appareils et ses règles à la création du code',
    () {
      final old = roster();
      final lou = old.editGroup(null, 'Lou', {phone, tablet});
      old.allowed[lou] = {'org.example.draw'};
      final r = FamilyRoster.read(1, jsonDecode(jsonEncode(old.toJson())));
      expect(
        () => r.editProfile(null, 'Noé', {tablet}, verifier: noeCode),
        throwsA(isA<FamilyError>()),
      );
      expect(r.profiles, {lou: 'Lou'});
      r.editProfile(lou, 'Lou', {phone, tablet}, verifier: louCode);
      final noe = r.editProfile(null, 'Noé', {tablet}, verifier: noeCode);
      expect(r.toJson(), isNot(contains('groups')));
      expect(r.profilesFor(phone), {lou});
      expect(r.profilesFor(tablet), {lou, noe});
      expect(r.plans[lou]!.toJson(), old.plans[lou]!.toJson());
      expect(r.allowed[lou], {'org.example.draw'});
      expect(r.allowed[noe], isEmpty);
    },
  );

  testWidgets(
    'Un appareil partagé conserve les deux profils et le code inchangé',
    (tester) async {
      final context = await _open(tester);
      final r = roster();
      final noe = r.editProfile(null, 'Noé', {phone}, verifier: noeCode);
      final lou = r.editProfile(null, 'Lou', {tablet}, verifier: louCode);
      final result = showDialog<ProfileEdit>(
        context: context,
        builder: (_) => FamilyProfileEditor(
          roster: r,
          id: noe,
          derive: (_) async => fail('Aucun nouveau code'),
        ),
      );
      await tester.pumpAndSettle();
      final name = find.byType(TextField).first;
      expect(tester.widget<TextField>(name).controller!.text, 'Noé');
      expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .map((tile) => tile.value),
        [true, false],
      );
      await tester.enterText(name, ' lOu ');
      await _tap(tester, 'Enregistrer');
      expect(find.text('Ce prénom est déjà utilisé.'), findsOneWidget);
      await tester.enterText(name, ' Noé ');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final tabletTile = find.widgetWithText(CheckboxListTile, 'Tablette');
      await Scrollable.ensureVisible(tester.element(tabletTile), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(tabletTile);
      await tester.pumpAndSettle();
      expect(find.textContaining('Aussi utilisé par Lou'), findsOneWidget);
      await _tap(tester, 'Enregistrer');
      final profile = (await result)!;
      expect(profile.verifier, isNull);
      r.editProfile(noe, profile.name, profile.channels);
      expect(r.channelsFor(noe), {phone, tablet});
      expect(r.profilesFor(tablet), {lou, noe});
      expect(r.assignments[tablet], isNull);
      final restored = FamilyRoster.read(2, jsonDecode(jsonEncode(r.toJson())));
      expect(restored.profilesFor(tablet), {lou, noe});
      expect(restored.channelsFor(lou), {tablet});
      expect(
        () => restored.editProfile(noe, 'Noé', {phone}, verifier: louCode),
        throwsA(isA<FamilyError>()),
      );
      restored.removeGroup(lou);
      expect(restored.profilesFor(tablet), {noe});
    },
  );
  testWidgets('Le profil exige un code confirmé avant même l’association', (
    tester,
  ) async {
    final context = await _open(tester);
    final r = roster();
    final result = showDialog<ProfileEdit>(
      context: context,
      builder: (_) => FamilyProfileEditor(
        roster: r,
        derive: (pin) async {
          expect(pin, '0123');
          return louCode;
        },
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, 'Créer');
    expect(find.textContaining('40 caractères'), findsOneWidget);
    final fields = find.byType(TextField);
    await tester.enterText(fields.first, 'Lou');
    await tester.enterText(fields.at(1), '0123');
    await _tap(tester, 'Créer');
    expect(find.textContaining('deux codes sont différents'), findsOneWidget);
    await tester.enterText(fields.at(2), '0123');
    await _tap(tester, 'Créer');
    final value = (await result)!;
    expect(value.name, 'Lou');
    expect(value.channels, isEmpty);
    expect(value.verifier, louCode);
  });
  testWidgets('La fiche d’une tablette permet de retirer un seul enfant', (
    tester,
  ) async {
    final context = await _open(tester);
    final r = roster();
    final noe = r.editProfile(null, 'Noé', {phone, tablet}, verifier: noeCode);
    final lou = r.editProfile(null, 'Lou', {tablet}, verifier: louCode);
    final result = showDialog<({bool create, Set<String> ids})>(
      context: context,
      builder: (_) =>
          DeviceProfilesDialog(roster: r, name: 'Tablette', channel: tablet),
    );
    await tester.pumpAndSettle();
    await _tap(tester, 'Noé');
    await _tap(tester, 'Enregistrer');
    r.assign(tablet, (await result)!.ids);
    expect(r.profilesFor(tablet), {lou});
    expect(r.channelsFor(noe), {phone});
  });
}
