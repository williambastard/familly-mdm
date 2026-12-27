import 'dart:convert';

import 'package:familly_mdm/child_dashboard.dart';
import 'package:familly_mdm/child_plan.dart';
import 'package:familly_mdm/components.dart';
import 'package:familly_mdm/family.dart';
import 'package:familly_mdm/remote_install.dart';
import 'package:familly_mdm/screen_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const phone = {
  'channel': 'be45cb2605bf36bebde684841a28f0fd',
  'code': '0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45',
  'name': 'Téléphone',
  'platform': 'android',
};
const art = {'label': 'Dessin', 'packageName': 'org.test.art'};
const game = {'label': 'Jeu', 'packageName': 'org.test.game'};
const devices = [
  {
    ...phone,
    'apps': [art, game],
  },
  {
    'name': 'Tablette',
    'channel': 'tablet',
    'apps': [art],
  },
];

Future<BuildContext> open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: familyTheme(),
      home: const Scaffold(body: Text('Test')),
    ),
  );
  return tester.element(find.text('Test'));
}

Future<void> tap(WidgetTester tester, String text) async {
  final item = find.text(text).last;
  await tester.ensureVisible(item);
  await tester.pumpAndSettle();
  await tester.tap(item);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Installer partout ignore les appareils déjà équipés', (
    tester,
  ) async {
    final context = await open(tester);
    final result = showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => const InstallDialog(
        devices: [
          ...devices,
          {'channel': 'home', 'name': 'Maison', 'apps': []},
        ],
        apps: [game],
        allowed: {'org.test.game'},
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'Installer sur tous ses appareils');
    await tap(tester, 'Jeu');
    await tap(tester, 'Envoyer à tous');
    expect(await result, {
      'channels': ['tablet', 'home'],
      'packageName': 'org.test.game',
    });
  });

  test(
    'Deux semaines indépendantes et vacances inclusives du lundi au dimanche',
    () {
      final plan = ChildPlan(
        school: List.generate(7, (i) => i),
        holiday: List.generate(7, (i) => i + 10),
        mode: 'dates',
        from: DateTime(2026, 12, 21),
        until: DateTime(2026, 12, 27),
      );
      final read = ChildPlan.read(plan.toJson());
      expect(read.minutes(DateTime(2026, 12, 20)), 6);
      expect(read.minutes(DateTime(2026, 12, 21)), 10);
      expect(read.minutes(DateTime(2026, 12, 27, 23, 59)), 16);
      expect(read.minutes(DateTime(2026, 12, 28)), 0);
      expect(() => ChildPlan.standard(1441), throwsFormatException);
      expect(
        () => ChildPlan.read({
          ...plan.toJson(),
          'school': [0],
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'Le planning et les applications sont conservés sans divulguer les paquets',
    () async {
      late FamilyJson update;
      final api = FamilyApi(
        defaultFamilyServer,
        FamilyApi.generateCode(),
        transport: (_, _, body) async {
          update = body!;
          return {};
        },
      );
      final parent = await api.create('Parent', [phone]);
      final saved = await api.edit(parent, (r) {
        final key = r.editGroup(null, 'Lou', {phone['channel']!});
        r.plans[key] = ChildPlan.standard(55);
        r.allowed[key] = {'org.test.art'};
      });
      expect(jsonEncode(update), isNot(contains('org.test.art')));
      final roster = FamilyAccount.read(saved.save()).roster!;
      final id = roster.groups.keys.single;
      expect(roster.allowed[id], {'org.test.art'});
      expect(roster.plans[id]!.school, List.filled(7, 55));
      expect((update['appSync'] as Map).values.single['time']['id'], id);
      final copy = roster.edited()..removeGroup(id);
      expect(copy.allowed, isEmpty);
      expect(copy.plans, isEmpty);
      expect(roster.plans, isNotEmpty);
    },
  );

  testWidgets('Le planning valide les minutes et préserve chaque semaine', (
    tester,
  ) async {
    final context = await open(tester);
    final result = showDialog<ChildPlan>(
      context: context,
      builder: (_) => PlanEditor(name: 'Lou', plan: ChildPlan.standard()),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1500');
    await tap(tester, 'Enregistrer');
    expect(find.text('0 à 1 440'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '0');
    await tap(tester, 'Semaine de vacances');
    await tester.enterText(find.byType(TextField).first, '90');
    await tester.scrollUntilVisible(
      find.text('Vacances'),
      -160,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, 'Vacances');
    await tap(tester, 'Enregistrer');
    final plan = (await result)!;
    expect(plan.school, [0, 30, 30, 30, 30, 30, 30]);
    expect(plan.holiday, [90, 30, 30, 30, 30, 30, 30]);
    expect(plan.mode, 'holiday');
  });

  testWidgets('Une seule sélection pour deux appareils', (tester) async {
    final context = await open(tester);
    final result = showDialog<({Set<String>? allowed})>(
      context: context,
      builder: (_) =>
          const ChildAppsEditor(name: 'Lou', allowed: null, devices: devices),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'Limiter à ma sélection');
    expect(find.text('Dessin'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Jeu'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, 'Jeu');
    await tap(tester, 'Enregistrer');
    expect((await result)!.allowed, {'org.test.art'});
  });

  testWidgets('Activer les vacances affiche immédiatement leurs durées', (
    tester,
  ) async {
    final context = await open(tester);
    final plan = ChildPlan(
      school: List.filled(7, 40),
      holiday: List.filled(7, 80),
      mode: 'holiday',
    );
    final result = showDialog<ChildPlan>(
      context: context,
      builder: (_) => PlanEditor(name: 'Lou', plan: plan),
    );
    await tester.pumpAndSettle();
    String monday() =>
        tester.widget<TextField>(find.byType(TextField).first).controller!.text;
    expect(monday(), '80');
    await tap(tester, 'École');
    expect(monday(), '40');
    await tap(tester, 'Vacances');
    expect(monday(), '80');
    await tap(tester, 'Enregistrer');
    expect((await result)!.toJson(), plan.toJson());
  });

  testWidgets('La vérification du solde ne signale pas une fin de quota', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              TimeOut(
                const {'checkingTime': true, 'numbers': <String>[]},
                onAnswer: null,
                onCall: (_) {},
                onEmergency: () {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Vérification en cours'), findsOneWidget);
    expect(find.text('Time Out !'), findsNothing);
    expect(find.text('Appel d’urgence'), findsOneWidget);
  });

  testWidgets(
    'Installation sur la cible choisie uniquement et contrôle du lien',
    (tester) async {
      final context = await open(tester);
      final result = showDialog<Map<String, Object?>>(
        context: context,
        builder: (_) =>
            const InstallDialog(devices: [devicesTablet], apps: [game]),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'https://example.org/store/apps/details?id=org.test.game',
      );
      await tap(tester, 'Envoyer');
      expect(find.textContaining('Vérifiez le lien'), findsOneWidget);
      await tap(tester, 'Jeu');
      await tap(tester, 'Envoyer');
      expect(await result, {
        'channel': 'tablet',
        'packageName': 'org.test.game',
      });
      expect(
        installPackage(
          'https://play.google.com/store/apps/details?id=org.test.game&hl=fr',
        ),
        'org.test.game',
      );
    },
  );
}

const devicesTablet = {
  'name': 'Tablette',
  'channel': 'tablet',
  'apps': [art],
};
