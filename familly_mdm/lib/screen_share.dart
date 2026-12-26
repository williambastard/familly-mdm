import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';

enum ShareDuration { twoMinutes, untilLock }

class ScreenShareDialog extends StatelessWidget {
  const ScreenShareDialog({super.key});

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Partager mon écran ?'),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Pendant le partage, les parents associés peuvent ouvrir et rouvrir le direct sans te redemander ton accord. Ils voient ton écran sans le son.\n\n'
          'Choisis une seule application si Android le propose. Évite de montrer des mots de passe ou des messages privés.\n\n'
          'Pour arrêter, éteins l’écran ou touche « Arrêter » dans la notification.',
        ),
        space,
        OutlinedButton(
          onPressed: () => Navigator.pop(context, ShareDuration.twoMinutes),
          child: const Text('Pendant 2 minutes'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => Navigator.pop(context, ShareDuration.untilLock),
          child: const Text(
            'Jusqu’au verrouillage',
            textAlign: TextAlign.center,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
    ],
  );
}

/// Frames belong to this unlocked view only. Never put them into the image cache.
class SharedScreen extends StatefulWidget {
  const SharedScreen({super.key, required this.name, required this.readFrame});

  final String name;
  final Future<Map<Object?, Object?>?> Function() readFrame;

  @override
  State<SharedScreen> createState() => _SharedScreenState();
}

class _SharedScreenState extends State<SharedScreen>
    with WidgetsBindingObserver {
  Timer? next;
  Timer? expiry;
  ui.Image? image;
  int? lastFrame;
  String? error;
  bool closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
  }

  void stop() {
    closed = true;
    next?.cancel();
    expiry?.cancel();
    image?.dispose();
    image = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && !closed) {
      stop();
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    }
  }

  void replace(ui.Image? value, {String? problem}) {
    image?.dispose();
    expiry?.cancel();
    setState(() {
      image = value;
      error = problem;
    });
  }

  Future<ui.Image> decode(Uint8List jpeg) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(jpeg);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width > 960 || descriptor.height > 960) {
          throw const FormatException();
        }
        final codec = await descriptor.instantiateCodec();
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  Future<void> refresh() async {
    if (closed) return;
    try {
      final frame = await widget.readFrame();
      if (closed) return;
      if (frame == null) {
        if (image != null || error != null) replace(null);
      } else {
        final timestamp = frame['capturedAt'] as int;
        if (lastFrame == null || timestamp > lastFrame!) {
          final decoded = await decode(frame['jpeg'] as Uint8List);
          final age = DateTime.now().millisecondsSinceEpoch - timestamp;
          if (closed || age.abs() >= 5000) {
            decoded.dispose();
          } else {
            lastFrame = timestamp;
            replace(decoded);
            expiry = Timer(
              Duration(milliseconds: 5000 - age.clamp(0, 5000)),
              () {
                if (!closed) replace(null);
              },
            );
          }
        }
      }
    } on PlatformException catch (e) {
      if (!closed) replace(null, problem: e.message ?? 'Partage indisponible.');
      return;
    } catch (_) {
      if (!closed) {
        replace(null, problem: 'Impossible de lire l’image partagée.');
      }
      return;
    }
    if (!closed) {
      next = Timer(Duration(milliseconds: image == null ? 1200 : 500), refresh);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: CloseButton(onPressed: () => Navigator.pop(context)),
      title: Text(widget.name),
    ),
    body: SafeArea(
      child: image == null
          ? Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: Column(
                  children: [
                    const Icon(
                      Icons.screen_share_outlined,
                      size: 46,
                      color: forest,
                    ),
                    SectionTitle(
                      error != null
                          ? 'Partage indisponible'
                          : lastFrame == null
                          ? 'En attente du partage'
                          : 'Partage interrompu',
                    ),
                    Text(
                      error ?? 'Si le partage est actif, le direct s’affichera automatiquement. Sinon, sur le téléphone de l’enfant, touchez « Partager mon écran », choisissez une durée et confirmez dans Android.',
                      textAlign: TextAlign.center,
                    ),
                    if (error != null) ...[
                      space,
                      OutlinedButton(
                        onPressed: () {
                          replace(null);
                          refresh();
                        },
                        child: const Text('Réessayer'),
                      ),
                    ],
                  ],
                ),
              ),
            )
          : Column(
              children: [
                Expanded(
                  child: ColoredBox(
                    color: Colors.black,
                    child: InteractiveViewer(
                      child: SizedBox.expand(
                        child: RawImage(image: image, fit: BoxFit.contain),
                      ),
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'En direct · Lecture seule · Sans son\n'
                    'Vous pouvez rouvrir le direct tant que le partage reste actif.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
    ),
  );
}
