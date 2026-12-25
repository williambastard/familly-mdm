import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'components.dart';

class PairChildDialog extends StatefulWidget {
  const PairChildDialog({super.key, this.requestCamera});

  // Android needs to distinguish the permission prompt from leaving the app.
  // On iOS the scanner requests access when the preview opens.
  final Future<bool> Function()? requestCamera;

  @override
  State<PairChildDialog> createState() => _PairChildDialogState();
}

class _PairChildDialogState extends State<PairChildDialog> {
  final name = TextEditingController();
  final code = TextEditingController();
  bool scanning = false;
  bool scanned = false;
  bool showCode = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> scan() async {
    FocusScope.of(context).unfocus();
    setState(() {
      scanning = true;
      error = null;
    });
    try {
      if (await widget.requestCamera?.call() == false) {
        error = 'Accès à la caméra refusé. Vous pouvez saisir le code.';
        return;
      }
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      final value = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => const _PairScanner(),
        ),
      );
      if (!mounted || value == null) return;
      code.text = value;
      scanned = true;
      showCode = false;
    } on PlatformException {
      error = 'Caméra indisponible. Vous pouvez saisir le code.';
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  void submit() {
    final label = name.text.trim();
    if (label.isEmpty || label.length > 40) {
      setState(() => error = 'Indiquez un nom de 1 à 40 caractères.');
    } else if (code.text.trim().isEmpty) {
      setState(() => error = 'Scannez le QR code ou saisissez le code.');
    } else {
      Navigator.pop(context, (name: label, code: code.text.trim()));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Associer un téléphone'),
    insetPadding: const EdgeInsets.all(16),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Sur le téléphone Android de l’enfant, ouvrez Espace parent → Réglages → Code d’association.',
        ),
        space,
        TextField(
          controller: name,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Nom du téléphone'),
        ),
        space,
        OutlinedButton.icon(
          onPressed: scanning ? null : scan,
          icon: const Icon(Icons.qr_code_scanner),
          label: Text(scanned ? 'Scanner à nouveau' : 'Scanner le QR code'),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            scanned ? 'Code scanné' : 'ou saisissez le code',
            textAlign: TextAlign.center,
            style: const TextStyle(color: forest),
          ),
        ),
        TextField(
          controller: code,
          obscureText: !showCode,
          maxLines: showCode ? null : 1,
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.done,
          enableSuggestions: false,
          autocorrect: false,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 16),
          decoration: InputDecoration(
            labelText: 'Code d’association',
            helperText: 'Avec ou sans tirets',
            suffixIcon: IconButton(
              tooltip: showCode ? 'Masquer le code' : 'Afficher le code',
              onPressed: () => setState(() => showCode = !showCode),
              icon: Icon(
                showCode
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
            ),
          ),
          onChanged: (_) {
            if (scanned) setState(() => scanned = false);
          },
          onSubmitted: scanning ? null : (_) => submit(),
        ),
        if (error != null) ...[
          const SizedBox(height: 10),
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: scanning ? null : submit,
        child: const Text('Associer'),
      ),
    ],
  );
}

class _PairScanner extends StatefulWidget {
  const _PairScanner();

  @override
  State<_PairScanner> createState() => _PairScannerState();
}

class _PairScannerState extends State<_PairScanner>
    with WidgetsBindingObserver {
  final camera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  // Only accept the printed association format. The native addChild handler
  // checks its checksum and the current parent session before saving it.
  static final _format = RegExp(r'^(?:[0-9a-fA-F]{4}-){8}[0-9a-fA-F]{4}$');
  bool invalid = false;
  bool finished = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The first permission prompt can temporarily make the app inactive.
    if (finished || !camera.value.hasCameraPermission) return;
    if (state == AppLifecycleState.inactive) {
      unawaited(camera.stop());
    } else if (state == AppLifecycleState.resumed &&
        !camera.value.isStarting &&
        ModalRoute.isCurrentOf(context) == true) {
      unawaited(camera.start());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(camera.dispose());
    super.dispose();
  }

  void detect(BarcodeCapture capture) {
    if (finished || !mounted || ModalRoute.isCurrentOf(context) != true) return;
    if (capture.barcodes.isEmpty) return;
    final barcode = capture.barcodes.length == 1
        ? capture.barcodes.single
        : null;
    final value = barcode?.rawValue;
    if (barcode?.format != BarcodeFormat.qrCode ||
        value == null ||
        !_format.hasMatch(value)) {
      if (!invalid) setState(() => invalid = true);
      return;
    }
    finished = true;
    unawaited(camera.stop());
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scanner le QR code')),
    body: SafeArea(
      minimum: const EdgeInsets.all(16),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: MobileScanner(
                    controller: camera,
                    onDetect: detect,
                    errorBuilder: (_, error) => Center(
                      child: Text(
                        error.errorCode ==
                                MobileScannerErrorCode.permissionDenied
                            ? 'Autorisez l’accès à la caméra dans les réglages du téléphone ou saisissez le code.'
                            : 'Caméra indisponible. Saisissez le code à la main.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          space,
          Text(
            invalid
                ? 'QR code non reconnu. Cadrez uniquement le code d’association Familly MDM.'
                : 'Cadrez le QR code affiché sur le téléphone de l’enfant.',
            textAlign: TextAlign.center,
            style: TextStyle(color: invalid ? amber : forest),
          ),
          space,
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Saisir le code'),
          ),
        ],
      ),
    ),
  );
}
