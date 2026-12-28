import 'dart:async';

import 'package:familly_mdm/child_dashboard.dart';
import 'package:familly_mdm/child_plan.dart';
import 'package:familly_mdm/family.dart';
import 'package:familly_mdm/main.dart';
import 'package:familly_mdm/punishment.dart';
import 'package:familly_mdm/screen_time.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _phone = {
  'channel': 'be45cb2605bf36bebde684841a28f0fd',
  'code': '0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45',
  'name': 'Téléphone',
  'platform': 'android',
};

// Widget tests advance the countdown with pump(). Time spent building the
// first frame on a busy machine must not age the relay sample.
class _SampleClock extends FamilyClock {
  _SampleClock(super.result, {super.roundTripMs});

  @override
  int get elapsed => transit;
}

FamilyJson _balance(int charged, List<int> running) => {
  'minutes': 30,
  'charged': charged,
  'renewAt': 1800000000000,
  'running': running,
};

void main() {
  test(
    'Une mesure plus précise corrige le retard de la première connexion',
    () {
      const instant = 1800000000000;
      final slow = FamilyClock({'serverTime': instant}, roundTripMs: 1800);
      final fast = FamilyClock({
        'serverTime': instant,
        'waitedMs': 6000,
      }, roundTripMs: 6080);
      expect(fast.improves(slow), isTrue);
      expect(slow.improves(fast), isFalse);
      expect(fast.improves(fast), isFalse);
    },
  );

  testWidgets(
    'La punition suit le relais même si le parent a une autre heure',
    (tester) async {
      const now = 1800000000000;
      final clock = _SampleClock({
        'serverTime': now,
        'waitedMs': 6000,
      }, roundTripMs: 6500);
      expect(clock.transit, 250);
      await tester.pumpWidget(
        MaterialApp(
          home: PunishmentStatus.parent(
            {
              'started': now - 899400,
              'deadline': now + 30600,
              'minutes': 15,
              'answered': 2,
              'total': 15,
            },
            offline: false,
            clock: clock,
          ),
        ),
      );
      expect(
        find.textContaining('2 / 15 questions · 00 min 31 s'),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.textContaining('2 / 25 questions · 00 min 30 s'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 30));
      expect(find.textContaining('Temps écoulé'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Le relevé local passe à la seconde suivante en cours de seconde',
    (tester) async {
      const now = 1800000000000;
      await tester.pumpWidget(
        MaterialApp(
          home: LocalTimeLabel({
            'sampledAt': now - 750,
            'remaining': 60000,
            'used': 0,
            'counting': true,
          }, now: () => DateTime.fromMillisecondsSinceEpoch(now)),
        ),
      );
      expect(find.text('En direct · 1 min 00 s'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('En direct · 0 min 59 s'), findsOneWidget);
      expect(find.text('Temps utilisé · 0 min 01 s'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Un parent lance puis arrête la punition du profil sélectionné', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const channel = MethodChannel('org.familly.mdm/control');
    final messenger = tester.binding.defaultBinaryMessenger;
    late FamilyAccount account;
    late String child;
    final commands = <FamilyJson>[];
    final session = 'f' * 32;
    Future<FamilyJson> transport(Uri uri, String auth, FamilyJson? body) async {
      if (body != null) {
        if (uri.path.endsWith('/punishment')) {
          expect(auth, startsWith('FamillyParent '));
          commands.add(body);
        }
        return {};
      }
      if (!uri.pathSegments.contains('time-live')) {
        return {'version': account.roster!.version, 'pending': []};
      }
      if (uri.pathSegments.last != 'time-live') {
        return Completer<FamilyJson>().future;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      return {
        'version': account.roster!.version,
        'revision': 'a' * 64,
        'budgets': {
          child: {
            ..._balance(0, []),
            if (commands.length == 1)
              'punishment': {
                'id': session,
                'minutes': 15,
                'started': now,
                'deadline': now + 900000,
                'answered': 0,
                'correct': 0,
                'total': 15,
              },
          },
        },
      };
    }

    account = (await tester.runAsync(() async {
      final api = FamilyApi(
        defaultFamilyServer,
        FamilyApi.generateCode(),
        transport: transport,
      );
      final parent = await api.create('Parent', [_phone]);
      return api.edit(parent, (r) {
        child = r.editGroup(null, 'Lou', {_phone['channel']!});
      });
    }))!;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'familyRead') return account.save();
      if (call.method == 'state') {
        return {
          'configured': true,
          'admin': true,
          'parent': true,
          'ios': true,
          'familySupported': true,
          'relay': true,
          'children': [_phone],
          'requests': [],
        };
      }
      fail('Appel inattendu ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(home: FamilyHome(familyTransport: transport)),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    tester.view.physicalSize = const Size(320, 700);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationDestination), findsNWidgets(5));
    expect(find.byType(FamilyChildCard), findsNothing);
    await tap('Séries');
    expect(find.byType(FamilyChildCard), findsNothing);
    expect(find.text('Séries d’exercices'), findsOneWidget);
    await tap('Téléphones');
    expect(find.byType(FamilyChildCard), findsNothing);
    expect(find.text('Code Famille'), findsOneWidget);
    await tap('Réglages');
    expect(find.byType(FamilyChildCard), findsNothing);
    expect(find.text('Code Famille'), findsNothing);
    await tap('Enfants');
    expect(find.byType(FamilyChildCard), findsOneWidget);
    expect(find.text('Code Famille'), findsNothing);
    tester.view.physicalSize = const Size(390, 1400);
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();
    await tap('Mode punition');
    await tap('Lancer la punition');
    expect(commands.single, {
      'version': account.roster!.version,
      'child': child,
      'minutes': 15,
    });
    expect(find.textContaining('0 / 15 questions'), findsOneWidget);
    await tap('Punition en cours');
    await tap('Arrêter la punition');
    expect(commands.last, {
      'version': account.roster!.version,
      'child': child,
      'session': session,
    });
    expect(find.text('Mode punition'), findsOneWidget);
  });

  testWidgets('Un ancien relevé local ne décompte plus en direct', (
    tester,
  ) async {
    var now = 1800000000000;
    Future<void> show(int age, bool counting) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocalTimeLabel({
            'sampledAt': now - age,
            'remaining': 90000,
            'counting': counting,
          }, now: () => DateTime.fromMillisecondsSinceEpoch(now)),
        ),
      ),
    );
    await show(5000, true);
    expect(find.text('En direct · 1 min 25 s'), findsOneWidget);
    now += 1000;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('En direct · 1 min 24 s'), findsOneWidget);
    await show(15000, false);
    expect(find.text('En pause · 1 min 30 s'), findsOneWidget);
    await show(90000, true);
    expect(find.text('En attente d’une mesure récente'), findsOneWidget);
    await show(90000, false);
    expect(find.text('Dernière mesure · 1 min 30 s'), findsOneWidget);
  });

  testWidgets('Le relevé local repart à zéro avec le bonus restant', (
    tester,
  ) async {
    var now = 1800000000000;
    Future<void> show(int used, int remaining) => tester.pumpWidget(
      MaterialApp(
        home: LocalTimeLabel({
          'sampledAt': now,
          'remaining': remaining,
          'used': used,
          'counting': true,
        }, now: () => DateTime.fromMillisecondsSinceEpoch(now)),
      ),
    );
    await show(1810000, 50000);
    expect(find.text('Temps utilisé · 30 min 10 s'), findsOneWidget);
    now += 1000;
    await show(0, 1850000);
    expect(find.text('Temps utilisé · 0 min 00 s'), findsOneWidget);
    expect(find.text('En direct · 30 min 50 s'), findsOneWidget);
    now += 1000;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Temps utilisé · 0 min 01 s'), findsOneWidget);
    expect(find.text('En direct · 30 min 49 s'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('Le temps des autres écrans respecte le plafond local et le bonus', () {
    final time = {
      'remaining': 95000,
      'groupRemaining': 95000,
      'peerCredits': [20000, 5000],
    };
    expect(displayedTime(time, 10000), 70000);
    expect(displayedTime({...time, 'remaining': 30000}, 10000), 20000);
    expect(
      displayedTime({
        ...time,
        'bonusRemaining': 60000,
        'groupRemaining': 35000,
      }, 10000),
      70000,
    );
    expect(displayedTime({'remaining': 30000}, 10000), 20000);
  });

  testWidgets(
    'Deux écrans décomptent deux secondes puis chacun s’arrête à sa réserve',
    (tester) async {
      final clock = FamilyClock({});
      Future<void> show(FamilyJson balance) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                FamilyChildCard(
                  name: 'Lou',
                  devices: const ['Tablette', 'Téléphone'],
                  plan: ChildPlan.standard(),
                  balance: balance,
                  clock: clock,
                  appCount: null,
                  onEdit: () {},
                  onPlan: () {},
                  onApps: () {},
                  onInstall: null,
                  onRemove: () {},
                ),
              ],
            ),
          ),
        ),
      );
      final running = _balance(60000, [10000, 5000]);
      await show(running);
      expect(find.text('29 min 15 s sur 30 min'), findsOneWidget);
      expect(find.text('Temps utilisé · 0 min 45 s'), findsOneWidget);
      expect(find.text('En direct · 2 appareils actifs'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('29 min 14 s sur 30 min'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('29 min 13 s sur 30 min'), findsOneWidget);
      expect(find.text('Temps utilisé · 0 min 47 s'), findsOneWidget);
      await show(running);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('29 min 04 s sur 30 min'), findsOneWidget);
      expect(find.text('En direct · 1 appareil actif'), findsOneWidget);
      await tester.pump(const Duration(seconds: 20));
      expect(find.text('29 min 00 s sur 30 min'), findsOneWidget);
      await show(_balance(37000, []));
      await tester.pump(const Duration(seconds: 20));
      expect(find.text('29 min 23 s sur 30 min'), findsOneWidget);
      expect(find.text('Aucun appareil actif'), findsOneWidget);
    },
  );

  testWidgets(
    'Le parent voit la pause et ignore une réponse de la session précédente',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const channel = MethodChannel('org.familly.mdm/control');
      final messenger = tester.binding.defaultBinaryMessenger;
      final reads = <Completer<FamilyJson>>[];
      late FamilyAccount account;
      late String group;
      Future<FamilyJson> transport(
        Uri uri,
        String auth,
        FamilyJson? body,
      ) async {
        if (body != null) return {};
        if (uri.pathSegments.contains('time-live')) {
          expect(auth, startsWith('FamillyParent '));
          final read = Completer<FamilyJson>();
          reads.add(read);
          return read.future;
        }
        return {'version': account.roster!.version, 'pending': []};
      }

      account = (await tester.runAsync(() async {
        final api = FamilyApi(
          defaultFamilyServer,
          FamilyApi.generateCode(),
          transport: transport,
        );
        final parent = await api.create('Parent', [_phone]);
        return api.edit(parent, (r) {
          group = r.editGroup(null, 'Lou', {_phone['channel']!});
        });
      }))!;
      FamilyJson snapshot(String tag, FamilyJson balance) => {
        'version': account.roster!.version,
        'revision': tag * 64,
        'budgets': {group: balance},
      };
      var unlocked = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'state':
            return {
              'configured': true,
              'admin': unlocked,
              'parent': true,
              'ios': true,
              'familySupported': true,
              'relay': true,
              'children': unlocked ? [_phone] : [],
              'requests': [],
            };
          case 'familyRead':
            return account.save();
          case 'lock':
            unlocked = false;
            return null;
          default:
            fail('Appel inattendu ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(home: FamilyHome(familyTransport: transport)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enfants'));
      await tester.pumpAndSettle();
      expect(reads, hasLength(1));
      reads.single.complete(snapshot('a', _balance(30000, [29900])));
      await tester.pumpAndSettle();
      expect(find.text('En direct · 1 appareil actif'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(reads, hasLength(2));
      reads.last.complete(snapshot('b', _balance(2000, [])));
      await tester.pumpAndSettle();
      expect(find.text('29 min 58 s sur 30 min'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(reads, hasLength(3));
      await tester.tap(find.byTooltip('Verrouiller'));
      await tester.pumpAndSettle();
      reads.last.complete(snapshot('c', _balance(30000, [30000])));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Lou'), findsNothing);
      expect(find.textContaining('En direct'), findsNothing);
      expect(reads, hasLength(3));
    },
  );
}
