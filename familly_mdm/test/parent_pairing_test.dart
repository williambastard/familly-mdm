import 'dart:async';

import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

const _code = '0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45';
const _channel = MethodChannel('org.familly.mdm/control');

class _Camera extends MobileScannerPlatform {
  final captures = StreamController<BarcodeCapture>.broadcast();
  bool denied = false;
  bool running = false;

  @override
  Stream<BarcodeCapture?> get barcodesStream => captures.stream;
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Widget buildCameraView() => const SizedBox.expand();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    if (denied) {
      throw const MobileScannerException(
        errorCode: MobileScannerErrorCode.permissionDenied,
      );
    }
    running = true;
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      size: Size(480, 640),
    );
  }

  @override
  Future<void> stop() async {
    running = false;
  }

  @override
  Future<void> dispose() async {
    running = false;
  }

  void read(String data) => captures.add(
    BarcodeCapture(
      barcodes: [Barcode(format: BarcodeFormat.qrCode, rawValue: data)],
    ),
  );
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  late _Camera camera;
  late List<MethodCall> calls;
  bool admin = true;

  Future<void> open(
    WidgetTester tester, {
    bool android = false,
    bool grant = true,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final original = MobileScannerPlatform.instance;
    MobileScannerController.resetPlatformSessionOwner();
    MobileScannerPlatform.instance = camera = _Camera();
    calls = [];
    admin = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'state') {
        return {
          'configured': true,
          'admin': admin,
          'parent': true,
          'parentOnly': !android,
        };
      }
      calls.add(call);
      if (call.method == 'requestPairCamera') return grant;
      if (call.method == 'requestPushPermission') return false;
      if (call.method == 'addChild') return null;
      fail('Action inattendue ${call.method}');
    });
    addTearDown(() async {
      messenger.setMockMethodCallHandler(_channel, null);
      MobileScannerPlatform.instance = original;
      await camera.captures.close();
    });
    await tester.pumpWidget(const FamilyApp());
    await tester.pumpAndSettle();
    await _tap(tester, 'Associer un téléphone');
    await tester.enterText(find.byType(TextField).first, 'Léo');
    expect(camera.running, isFalse);
  }

  TextField codeField(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField).last);

  Future<void> toggle(WidgetTester tester) async {
    final visible = !codeField(tester).obscureText;
    final button = find.byTooltip(
      visible ? 'Masquer le code' : 'Afficher le code',
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(codeField(tester).obscureText, visible);
    expect(codeField(tester).controller!.text, _code);
  }

  testWidgets('L’iPhone scanne un seul code et attend la confirmation', (
    tester,
  ) async {
    await open(tester);
    await _tap(tester, 'Scanner le QR code');
    expect(camera.running, isTrue);
    camera.read('https://example.org/');
    await tester.pumpAndSettle();
    expect(find.textContaining('QR code non reconnu'), findsOneWidget);
    camera.read(_code);
    camera.read(_code);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Code scanné'), findsOneWidget);
    await tester.pump();
    expect(camera.running, isFalse);
    expect(calls, isEmpty);
    expect(codeField(tester).obscureText, isTrue);
    await toggle(tester);
    await _tap(tester, 'Associer');
    expect(calls.single.method, 'addChild');
    expect(calls.single.arguments, {'name': 'Léo', 'code': _code});
  });

  testWidgets(
    'Afficher puis masquer le code saisi manuellement après refus Android',
    (tester) async {
      await open(tester, android: true, grant: false);
      await _tap(tester, 'Scanner le QR code');
      expect(camera.running, isFalse);
      expect(calls.single.method, 'requestPairCamera');
      expect(find.textContaining('Accès à la caméra refusé'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, _code);
      await toggle(tester);
      await toggle(tester);
      await _tap(tester, 'Associer');
      expect(
        calls.singleWhere((call) => call.method == 'addChild').arguments,
        {'name': 'Léo', 'code': _code},
      );
    },
  );

  testWidgets('Le refus de la caméra iOS permet la saisie manuelle', (
    tester,
  ) async {
    await open(tester);
    camera.denied = true;
    await _tap(tester, 'Scanner le QR code');
    expect(find.textContaining('Autorisez l’accès'), findsOneWidget);
    await _tap(tester, 'Saisir le code');
    expect(codeField(tester).controller!.text, isEmpty);
    expect(calls, isEmpty);
  });

  testWidgets('Le code reste lisible et modifiable pendant la saisie', (
    tester,
  ) async {
    await open(tester);
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    final field = find.byType(TextField).last;
    await tester.enterText(field, _code.substring(0, 9));
    final eye = find.byTooltip('Afficher le code');
    await tester.ensureVisible(eye);
    await tester.tap(eye);
    await tester.pumpAndSettle();
    expect(codeField(tester).controller!.text, _code.substring(0, 9));
    expect(codeField(tester).obscureText, isFalse);
    final firstLineHeight = tester.getSize(field).height;
    await tester.enterText(field, _code);
    await tester.pumpAndSettle();
    expect(tester.getSize(field).height, greaterThan(firstLineHeight));
    expect(codeField(tester).obscureText, isFalse);
    await toggle(tester);
    expect(calls, isEmpty);
    await _tap(tester, 'Associer');
    expect(calls.single.arguments, {'name': 'Léo', 'code': _code});
  });

  testWidgets('Le verrouillage ferme la caméra et ignore un résultat tardif', (
    tester,
  ) async {
    await open(tester, android: true);
    await _tap(tester, 'Scanner le QR code');
    expect(camera.running, isTrue);
    admin = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    camera.read(_code);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await tester.pump();
    expect(camera.running, isFalse);
    expect(calls.single.method, 'requestPairCamera');
    expect(find.text('Déverrouiller'), findsOneWidget);
  });
}
