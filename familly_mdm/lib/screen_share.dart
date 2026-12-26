import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';

enum ShareDuration { twoMinutes, untilLock }

class ScreenInvitationCard extends StatelessWidget {
  const ScreenInvitationCard({
    super.key,
    required this.onAccept,
    required this.onDecline,
  });

  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) => Panel(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle('Ton parent souhaite voir ton écran'),
          const Text(
            'Tu peux refuser. Si tu acceptes, choisis une durée puis confirme le partage dans Android.',
          ),
          space,
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: onDecline,
                child: const Text('Refuser'),
              ),
              FilledButton(onPressed: onAccept, child: const Text('Accepter')),
            ],
          ),
        ],
      ),
    ),
  );
}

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

enum _InvitationStatus {
  sending('Envoi de la demande…', 'Connexion au relais familial.'),
  waiting(
    'Demande envoyée',
    'Votre enfant peut accepter ou refuser dans Familly. La demande expire au bout de 2 minutes.',
  ),
  accepted('Partage accepté', 'Le direct s’affichera dès la première image.'),
  declined('Partage refusé', 'Votre enfant n’a pas autorisé le partage.'),
  expired('Demande expirée', 'Aucune réponse reçue dans les 2 minutes.'),
  failed(
    'Échec de l’envoi',
    'Vérifiez la connexion au relais familial et réessayez.',
  );

  const _InvitationStatus(this.title, this.message);
  final String title;
  final String message;
}

/// One pending request per phone. The parent may have to unlock again to see the reply.
class ScreenRequest {
  Future<String>? _id;
  DateTime? _deadline;

  Duration get remaining =>
      _deadline?.difference(DateTime.now()) ?? Duration.zero;
  Future<String>? get pending => remaining > Duration.zero ? _id : null;

  Future<String> send(Future<String> Function() invite) {
    _deadline = DateTime.now().add(const Duration(minutes: 2));
    return _id = invite();
  }

  void clear() {
    _id = null;
    _deadline = null;
  }
}

/// A conditional read already waits at the relay. Throttle legacy relays that
/// return the same JPEG immediately, especially on a still screen.
Duration screenReadDelay({
  required Duration elapsed,
  required bool visible,
  required bool changed,
  required bool requesting,
}) {
  final period = visible ? (changed ? 40 : 100) : (requesting ? 200 : 650);
  final delay = Duration(milliseconds: period) - elapsed;
  return delay.isNegative ? Duration.zero : delay;
}

/// Frames belong to this unlocked view only. Never put them into the image cache.
class SharedScreen extends StatefulWidget {
  const SharedScreen({
    super.key,
    required this.name,
    required this.readFrame,
    required this.request,
    required this.invite,
    required this.readReply,
  });

  final String name;
  final Future<Map<Object?, Object?>?> Function(String? previous) readFrame;
  final ScreenRequest request;
  final Future<String> Function() invite;
  final Future<bool?> Function(String id) readReply;

  @override
  State<SharedScreen> createState() => _SharedScreenState();
}

class _SharedScreenState extends State<SharedScreen>
    with WidgetsBindingObserver {
  Timer? next;
  Timer? expiry;
  Timer? replyPoll;
  Timer? inviteExpiry;
  String? inviteId;
  _InvitationStatus? status;
  ui.Image? image;
  int? lastFrame;
  String? frameTag;
  String? error;
  bool closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (closed) return;
      final pending = widget.request.pending;
      if (pending != null) unawaited(waitForReply(pending));
      unawaited(refresh());
    });
  }

  void stop() {
    closed = true;
    replyPoll?.cancel();
    inviteExpiry?.cancel();
    next?.cancel();
    expiry?.cancel();
    image?.dispose();
    image = null;
  }

  void clearInvitation() {
    widget.request.clear();
    replyPoll?.cancel();
    inviteExpiry?.cancel();
    inviteId = null;
    status = null;
  }

  bool get requesting =>
      status == _InvitationStatus.sending || inviteId != null;

  void requestShare() {
    if (closed || requesting || image != null) return;
    unawaited(waitForReply(widget.request.send(widget.invite)));
  }

  Future<void> waitForReply(Future<String> sent) async {
    setState(() => status = _InvitationStatus.sending);
    try {
      final id = await sent;
      if (closed || status != _InvitationStatus.sending) return;
      setState(() {
        inviteId = id;
        status = _InvitationStatus.waiting;
      });
      inviteExpiry = Timer(widget.request.remaining, () {
        if (closed || inviteId != id) return;
        setState(() {
          final accepted = status == _InvitationStatus.accepted;
          clearInvitation();
          if (!accepted) status = _InvitationStatus.expired;
        });
      });
      await checkReply(id);
    } catch (_) {
      if (!closed && status == _InvitationStatus.sending) {
        widget.request.clear();
        setState(() => status = _InvitationStatus.failed);
      }
    }
  }

  Future<void> checkReply(String id) async {
    bool? accepted;
    try {
      accepted = await widget.readReply(id);
    } catch (_) {
      // A temporary network error is neither a rejection nor a reason to resend.
    }
    if (closed || inviteId != id) return;
    if (accepted == null) {
      replyPoll = Timer(const Duration(seconds: 3), () => checkReply(id));
    } else if (accepted) {
      setState(() => status = _InvitationStatus.accepted);
    } else {
      setState(() {
        clearInvitation();
        status = _InvitationStatus.declined;
      });
    }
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

  void replace(ui.Image? value, {String? problem, String? tag}) {
    image?.dispose();
    expiry?.cancel();
    setState(() {
      if (value != null) clearInvitation();
      image = value;
      frameTag = tag;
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
    final elapsed = Stopwatch()..start();
    var changed = false;
    try {
      final frame = await widget.readFrame(frameTag);
      if (closed) return;
      if (frame == null) {
        if (image != null || error != null) replace(null);
      } else if (frame['unchanged'] != true) {
        final timestamp = frame['capturedAt'] as int;
        if (lastFrame == null || timestamp > lastFrame!) {
          final decoded = await decode(frame['jpeg'] as Uint8List);
          final age = DateTime.now().millisecondsSinceEpoch - timestamp;
          if (closed || age.abs() >= 5000) {
            decoded.dispose();
          } else {
            lastFrame = timestamp;
            changed = true;
            replace(decoded, tag: frame['tag'] as String?);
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
      // One read at a time. Count transport and decoding towards the period.
      next = Timer(
        screenReadDelay(
          elapsed: elapsed.elapsed,
          visible: image != null,
          changed: changed,
          requesting: requesting,
        ),
        refresh,
      );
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
                          : status?.title ??
                                (lastFrame == null
                                    ? 'Aucun partage en cours'
                                    : 'Partage interrompu'),
                    ),
                    Text(
                      error ?? status?.message ?? 'Demandez à votre enfant de partager son écran. Le direct s’affichera ici après sa confirmation dans Android.',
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
                    ] else if (!requesting) ...[
                      space,
                      FilledButton.icon(
                        onPressed: requestShare,
                        icon: const Icon(Icons.screen_share_outlined),
                        label: const Text('Demander le partage'),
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
