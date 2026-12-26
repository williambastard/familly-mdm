import 'package:familly_mdm/components.dart';
import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

const _code = '0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45';

void main() {
  testWidgets('Le QR contient le code manuel complet sur un petit écran', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: familyTheme(), home: const Scaffold()),
    );
    await tester.pump();
    showCode(tester.element(find.byType(Scaffold)), _code, secret: true);
    await tester.pumpAndSettle();

    final qr = find.byType(QrImageView);
    expect(qr, findsOneWidget);
    expect(find.text(_code), findsOneWidget);
    expect(find.text('Copier'), findsNothing);
    expect(tester.getSize(qr).aspectRatio, 1);
    expect(tester.getCenter(qr).dx, 160);
    // QrImageView keeps its data private. Compare the rendered modules.
    final paint = tester.widget<CustomPaint>(
      find.descendant(of: qr, matching: find.byType(CustomPaint)),
    );
    final actual = paint.painter! as QrPainter;
    final expected = QrPainter(
      data: _code,
      version: QrVersions.auto,
      errorCorrectionLevel: actual.errorCorrectionLevel,
      gapless: actual.gapless,
    );
    await tester.runAsync(() async {
      final image = await actual.toImageData(198);
      final reference = await expected.toImageData(198);
      expect(image!.buffer.asUint8List(), reference!.buffer.asUint8List());
    });
    await tester.ensureVisible(find.text(_code));
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
    expect(find.text(_code), findsNothing);
  });

  testWidgets('Le verrouillage masque le QR et le code d’association', (
    tester,
  ) async {
    const channel = MethodChannel('org.familly.mdm/control');
    final messenger = tester.binding.defaultBinaryMessenger;
    var admin = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'state':
          return {'configured': true, 'admin': admin, 'parent': false};
        case 'pairCode':
          return _code;
        default:
          fail('Appel inattendu (${call.method})');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Réglages'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Code d’association'));
    await tester.tap(find.text('Code d’association'));
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text(_code), findsOneWidget);

    admin = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text(_code), findsNothing);
  });

  testWidgets(
    'Le QR propose de configurer le relais inactif avant la première synchronisation',
    (tester) async {
      const channel = MethodChannel('org.familly.mdm/control');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      var relay = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'state') {
          return {
            'configured': true,
            'admin': true,
            'parent': false,
            'linked': calls.contains('pairCode'),
            'relay': relay,
            'server': 'https://mdm.corevault.fr',
          };
        }
        calls.add(call.method);
        if (call.method == 'pairCode') return _code;
        if (call.method == 'relay') {
          expect(call.arguments, {
            'server': 'https://mdm.corevault.fr',
            'token': '',
          });
          relay = true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const FamilyApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Réglages'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Code d’association'));
      await tester.tap(find.text('Code d’association'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.tap(find.text('Configurer le relais'));
      await tester.pumpAndSettle();
      expect(calls, ['pairCode']);
      await tester.tap(find.text('Valider'));
      await tester.pumpAndSettle();
      expect(calls, ['pairCode', 'relay', 'sync']);
      expect(find.text('https://mdm.corevault.fr'), findsOneWidget);
    },
  );

  testWidgets('Un message chiffré reste copiable sans QR', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    showCode(tester.element(find.byType(Scaffold)), 'message de test');
    await tester.pumpAndSettle();
    expect(find.text('message de test'), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('Copier'), findsOneWidget);
  });
}
