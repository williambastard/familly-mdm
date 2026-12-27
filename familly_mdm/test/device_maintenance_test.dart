import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const control = MethodChannel('org.familly.mdm/control');
  const console = MethodChannel('org.familly.mdm/parent');
  for (final ios in [false, true]) {
    testWidgets(
      'La session familiale reste limitée sur un appareil enfant (iOS=$ios)',
      (tester) async {
        final messenger = tester.binding.defaultBinaryMessenger;
        var admin = true;
        var locks = 0;
        var forgotten = false;
        var remaining = 120000;
        messenger.setMockMethodCallHandler(control, (call) async {
          switch (call.method) {
            case 'lock':
              admin = false;
              locks++;
              return null;
            case 'state':
              return {
                'configured': true,
                'admin': admin,
                'ios': ios,
                'owner': !ios,
                'parent': false,
                'familyConsoleAvailable': admin,
                'familyConsoleEnrolled': admin,
                'adminRemainingMs': remaining,
              };
            default:
              fail('Commande locale imprévue ${call.method}');
          }
        });
        messenger.setMockMethodCallHandler(console, (call) async {
          expect(admin, isTrue);
          if (call.method == 'forgetConsole') {
            forgotten = true;
            return null;
          }
          expect(call.method, 'state');
          return {
            'configured': true,
            'admin': true,
            'parent': true,
            'ios': ios,
            'familyConsoleAvailable': true,
            'parentOnly': true,
            'adminRemainingMs': remaining,
            'children': [
              {'name': 'Maison', 'channel': 'home'},
            ],
          };
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(control, null);
          messenger.setMockMethodCallHandler(console, null);
        });
        tester.view.physicalSize = const Size(370, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(const FamilyApp());
        await tester.pumpAndSettle();
        expect(find.text('Téléphones'), findsOneWidget);
        await tester.tap(find.text('Réglages'));
        await tester.pumpAndSettle();
        expect(find.text('Déverrouillage du téléphone'), findsNothing);
        expect(find.text('Notifications des demandes'), findsNothing);
        await tester.tap(find.text('Retirer cet accès parent'));
        await tester.pumpAndSettle();
        expect(forgotten, isFalse);
        if (ios) {
          await tester.tap(find.text('Retirer l’accès'));
        } else {
          await tester.tap(find.text('Annuler'));
          await tester.pumpAndSettle();
          remaining = 4000;
          await tester.tap(find.text('Cet appareil'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Ma famille').first);
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 5));
        }
        await tester.pumpAndSettle();
        expect(locks, 1);
        expect(forgotten, ios);
        expect(find.text('Téléphones'), findsNothing);
        expect(find.text('Espace parent'), findsOneWidget);
      },
    );
  }
  for (final iphone in [true, false]) {
    testWidgets(
      'Les mêmes commandes ciblent un seul Android (iPhone=$iphone)',
      (tester) async {
        final messenger = tester.binding.defaultBinaryMessenger;
        final sent = <Object?>[];
        Future<Object?> parent(MethodCall call) async {
          if (call.method == 'childMaintenance') {
            sent.add(call.arguments);
            return null;
          }
          expect(call.method, 'state');
          return {
            'configured': true,
            'admin': true,
            'parent': true,
            'ios': iphone,
            'relay': true,
            'familyConsoleAvailable': !iphone,
            'children': [
              {
                'name': 'Tablette',
                'channel': 'tablet',
                'settings': {
                  'protected': true,
                  'maintenance': {
                    'version': '1.2.3',
                    'managedUpdates': true,
                    'catalog': {'version': 1, 'available': true},
                  },
                },
              },
            ],
          };
        }

        messenger.setMockMethodCallHandler(console, parent);
        messenger.setMockMethodCallHandler(
          control,
          iphone
              ? parent
              : (call) async {
                  expect(call.method, 'state');
                  return {
                    'configured': true,
                    'admin': true,
                    'owner': true,
                    'familyConsoleEnrolled': true,
                  };
                },
        );
        addTearDown(() {
          messenger.setMockMethodCallHandler(control, null);
          messenger.setMockMethodCallHandler(console, null);
        });
        tester.view.physicalSize = const Size(412, 1900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(const FamilyApp());
        await tester.pumpAndSettle();
        Future<void> tap(Finder item) async {
          await tester.ensureVisible(item);
          await tester.pumpAndSettle();
          await tester.tap(item);
          await tester.pumpAndSettle();
        }

        await tap(find.text('Téléphones'));
        expect(find.text('Voir l’écran'), findsOneWidget);
        expect(find.text('Temps d’écran'), findsOneWidget);
        await tap(find.text('Maintenance de l’appareil'));
        await tap(find.byTooltip('Actualiser la base d’exercices'));
        await tap(find.text('Forcer la mise à jour de Familly MDM'));
        expect(sent, [
          {'channel': 'tablet', 'action': 'catalog'},
        ]);
        await tap(find.text('Mettre à jour'));
        await tap(find.text('Effacer l’historique sur cet appareil'));
        await tap(find.text('Annuler'));
        expect(sent, [
          {'channel': 'tablet', 'action': 'catalog'},
          {'channel': 'tablet', 'action': 'update'},
        ]);
      },
    );
  }
}
