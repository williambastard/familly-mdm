import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'kid_art.dart';
import 'requests.dart';

const _slate = Color(0xff52627b);
const _title = TextStyle(
  color: ink,
  fontSize: 22,
  height: 1.15,
  fontWeight: FontWeight.w800,
  letterSpacing: -.55,
);

// AlertDialog already avoids the keyboard. Use the remaining height only
// to size the contents, keeping the actions outside the scrolling region.
class _MessageLayout {
  _MessageLayout(BuildContext context)
    : compact =
          MediaQuery.sizeOf(context).height -
              MediaQuery.viewInsetsOf(context).bottom <
          520,
      edge = MediaQuery.sizeOf(context).width < 360 ? 16 : 22;

  static const width = 420.0;
  final bool compact;
  final double edge;

  EdgeInsets get inset =>
      EdgeInsets.symmetric(horizontal: 16, vertical: compact ? 8 : 20);
  EdgeInsets get title => EdgeInsets.fromLTRB(edge, compact ? 14 : 24, edge, 0);
  EdgeInsets get content =>
      EdgeInsets.fromLTRB(edge, compact ? 12 : 20, edge, compact ? 4 : 10);
  EdgeInsets get actions =>
      EdgeInsets.fromLTRB(edge, compact ? 8 : 12, edge, compact ? 12 : 20);
}

class MessageComposer extends StatefulWidget {
  const MessageComposer({
    super.key,
    required this.devices,
    required this.onSend,
    this.initialChannel,
  });

  final List<RowData> devices;
  final String? initialChannel;
  final Future<void> Function(String channel, String text) onSend;

  @override
  State<MessageComposer> createState() => _MessageComposerState();
}

class _MessageComposerState extends State<MessageComposer> {
  final input = TextEditingController();
  late String? recipient =
      widget.initialChannel ??
      (widget.devices.length == 1
          ? widget.devices.single['channel'] as String
          : null);
  bool sending = false;
  String? error;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> send() async {
    final channel = recipient;
    final text = input.text.trim();
    if (channel == null || text.isEmpty || text.runes.length > 280 || sending) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      sending = true;
      error = null;
    });
    try {
      await widget.onSend(channel, text);
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, channel);
      }
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          sending = false;
          error = e.message ?? 'Envoi impossible. Vérifiez la connexion.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final layout = _MessageLayout(context);
    final selected = widget.devices
        .where((item) => item['channel'] == recipient)
        .firstOrNull;
    final length = input.text.runes.length;
    return PopScope(
      canPop: !sending,
      child: AlertDialog(
        backgroundColor: Colors.white,
        scrollable: true,
        insetPadding: layout.inset,
        titlePadding: layout.title,
        contentPadding: layout.content,
        actionsPadding: layout.actions,
        actionsOverflowButtonSpacing: 6,
        title: const Row(
          children: [
            CircleAvatar(
              backgroundColor: kidLilac,
              foregroundColor: indigo,
              child: Icon(Icons.mark_chat_unread_outlined, size: 21),
            ),
            SizedBox(width: 12),
            Expanded(child: Text('Message à l’écran', style: _title)),
          ],
        ),
        content: SizedBox(
          width: _MessageLayout.width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.devices.length == 1)
                Row(
                  children: [
                    const Icon(
                      Icons.smartphone_rounded,
                      color: _slate,
                      size: 19,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.devices.single['name'] as String,
                        style: const TextStyle(
                          color: ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: recipient,
                  isExpanded: true,
                  itemHeight: null,
                  decoration: const InputDecoration(
                    labelText: 'Destinataire',
                    prefixIcon: Icon(Icons.smartphone_rounded, size: 20),
                  ),
                  items: [
                    for (final device in widget.devices)
                      DropdownMenuItem(
                        value: device['channel'] as String,
                        child: Text(
                          device['name'] as String,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: sending
                      ? null
                      : (value) => setState(() => recipient = value),
                ),
              SizedBox(height: layout.compact ? 14 : 20),
              TextField(
                controller: input,
                enabled: !sending,
                minLines: layout.compact ? 2 : 3,
                maxLines: layout.compact ? 4 : 5,
                style: const TextStyle(
                  color: ink,
                  fontSize: 16,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                ),
                scrollPadding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() => error = null),
                decoration: InputDecoration(
                  fillColor: const Color(0xfff8f9ff),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: layout.compact ? 12 : 16,
                  ),
                  labelText: 'Votre message',
                  alignLabelWithHint: true,
                  hintText: 'Je viens te chercher à 17 h.',
                  counterText: '$length / 280',
                  errorText: length > 280 ? '280 caractères maximum' : null,
                ),
              ),
              if (input.text.isEmpty) ...[
                SizedBox(height: layout.compact ? 10 : 16),
                const Text(
                  'Messages rapides',
                  style: TextStyle(
                    color: ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final text in [
                      'À table !',
                      'Appelle-moi',
                      'Je suis là',
                    ])
                      ActionChip(
                        label: Text(text),
                        backgroundColor: kidLilac,
                        labelStyle: const TextStyle(
                          color: indigo,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                        shape: const StadiumBorder(),
                        side: BorderSide.none,
                        onPressed: sending
                            ? null
                            : () => setState(() {
                                input.value = TextEditingValue(
                                  text: text,
                                  selection: TextSelection.collapsed(
                                    offset: text.length,
                                  ),
                                );
                              }),
                      ),
                  ],
                ),
              ],
              if (error != null || selected != null)
                SizedBox(height: layout.compact ? 8 : 14),
              if (error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontWeight: FontWeight.w700,
                      height: 1.4,
                    ),
                  ),
                )
              else if (selected != null)
                Text(
                  selected['platform'] == 'ios'
                      ? 'Le message apparaîtra dans Familly à la prochaine synchronisation de l’iPhone. Les bannières dépendent des réglages iOS.'
                      : 'Sur Android géré, le message s’affiche par-dessus les applications, même en plein jeu. En mode limité, autorisez cet affichage sur le téléphone de l’enfant.',
                  style: const TextStyle(
                    color: _slate,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: _slate),
            onPressed: sending ? null : () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: indigo,
            ),
            onPressed:
                selected == null ||
                    input.text.trim().isEmpty ||
                    length > 280 ||
                    sending
                ? null
                : send,
            icon: sending
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded, size: 18),
            label: Text(sending ? 'Envoi…' : 'Envoyer'),
          ),
        ],
      ),
    );
  }
}

String noticePreview(RowData notice) {
  final text = notice['text'] as String;
  if (notice['kind'] == 'message') return text;
  return '${_noticeStyle(notice).title} · $text';
}

class ChildNoticeDialog extends StatelessWidget {
  const ChildNoticeDialog(this.items, {super.key, required this.history});
  final List<RowData> items;
  final bool history;

  String _date(int issued) {
    final date = DateTime.fromMillisecondsSinceEpoch(issued);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)} à ${date.hour} h ${two(date.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final layout = _MessageLayout(context);
    final single = !history && items.length == 1;
    final first = _noticeStyle(items.first);
    return AlertDialog(
      backgroundColor: kidPaper,
      surfaceTintColor: Colors.transparent,
      insetPadding: layout.inset,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
      scrollable: true,
      titlePadding: layout.title,
      contentPadding: layout.content,
      actionsPadding: layout.actions,
      title: Column(
        children: [
          if (single && items.single['kind'] == 'message')
            FoxMascot(size: layout.compact ? 68 : 96)
          else if (single)
            CircleAvatar(
              radius: 32,
              backgroundColor: first.tint,
              foregroundColor: first.ink,
              child: Icon(first.icon, size: 36),
            )
          else
            const Icon(Icons.notifications_rounded, color: indigo, size: 34),
          SizedBox(height: layout.compact ? 6 : 12),
          Text(
            history
                ? 'Mes notifications'
                : single
                ? first.title
                : '${items.length} nouvelles notifications',
            textAlign: TextAlign.center,
            style: _title,
          ),
          if (single) ...[
            const SizedBox(height: 6),
            Text(_date(items.first['issued'] as int), style: _dateStyle),
          ],
        ],
      ),
      content: SizedBox(
        width: _MessageLayout.width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in items) ...[
              if (item != items.first) const SizedBox(height: 14),
              _notice(item, single: single),
            ],
          ],
        ),
      ),
      actions: [
        SizedBox(
          width: _MessageLayout.width,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: indigo,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
            ),
            onPressed: () => Navigator.pop(context, true),
            icon: Icon(history ? Icons.close_rounded : Icons.done_rounded),
            label: Text(
              history ? 'Fermer' : 'J’ai lu',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
            ),
          ),
        ),
      ],
    );
  }

  static const _dateStyle = TextStyle(
    fontSize: 13,
    color: _slate,
    fontWeight: FontWeight.w500,
    letterSpacing: 0,
  );

  Widget _notice(RowData item, {required bool single}) {
    final style = _noticeStyle(item);
    final text = item['text'] as String;
    final short = single && text.runes.length < 90 && !text.contains('\n');
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: single ? 20 : 16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xffeee6da)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!single) ...[
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: style.tint,
                  foregroundColor: style.ink,
                  child: Icon(style.icon),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        style.title,
                        style: const TextStyle(
                          color: ink,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(_date(item['issued'] as int), style: _dateStyle),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          Text(
            text,
            textAlign: short ? TextAlign.center : TextAlign.start,
            style: TextStyle(
              color: ink,
              fontSize: single ? 20 : 17,
              height: 1.45,
              fontWeight: single ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

({String title, IconData icon, Color tint, Color ink}) _noticeStyle(
  RowData item,
) => switch (item['kind']) {
  'approved' => (
    title: 'Demande acceptée',
    icon: Icons.check_circle_rounded,
    tint: const Color(0xffcef5de),
    ink: const Color(0xff12694e),
  ),
  'denied' => (
    title: 'Demande refusée',
    icon: Icons.do_not_disturb_alt_rounded,
    tint: const Color(0xffffe2d9),
    ink: const Color(0xffa43f38),
  ),
  'failed' => (
    title: 'Installation impossible',
    icon: Icons.error_outline_rounded,
    tint: const Color(0xffffe9b9),
    ink: const Color(0xff87460e),
  ),
  _ => (
    title: 'Message de ton parent',
    icon: Icons.chat_bubble_rounded,
    tint: kidLilac,
    ink: indigo,
  ),
};

class ParentOverview extends StatelessWidget {
  const ParentOverview({
    super.key,
    required this.devices,
    required this.online,
    required this.onMessage,
    required this.onNotifications,
    required this.notifications,
  });
  final int devices;
  final bool online;
  final bool notifications;
  final VoidCallback onMessage;
  final VoidCallback? onNotifications;

  @override
  Widget build(BuildContext context) {
    final count = devices == 1
        ? '1 téléphone associé'
        : '$devices téléphones associés';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [ink, Color(0xff333d8b), indigo],
        ),
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [
          BoxShadow(
            color: Color(0x233d409a),
            offset: Offset(0, 7),
            blurRadius: 16,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final scaled = MediaQuery.textScalerOf(context).scale(14);
              final artWidth = (constraints.maxWidth - 58 - scaled * 10).clamp(
                0.0,
                116.0,
              );
              return Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Ma famille',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 23,
                            height: 1.15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.55,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          count,
                          style: const TextStyle(
                            fontSize: 14,
                            height: 1.25,
                            color: Color(0xffdee5ff),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (artWidth >= 64)
                    CustomPaint(
                      size: Size(artWidth, 56),
                      painter: const _PaperPlane(),
                    ),
                  if (online && onNotifications != null) ...[
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: notifications
                          ? 'Réglages des notifications'
                          : 'Activer les notifications des demandes',
                      onPressed: onNotifications,
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0x22ffffff),
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Color(0x45ffffff)),
                      ),
                      icon: Icon(
                        notifications
                            ? Icons.notifications_active_outlined
                            : Icons.notifications_off_outlined,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
          if (!online)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'Activez le relais familial pour envoyer des messages à distance.',
                style: TextStyle(color: Colors.white),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: indigo,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
            icon: Icon(
              online ? Icons.chat_bubble_outline_rounded : Icons.cloud_outlined,
              size: 20,
            ),
            label: Text(
              online ? 'Envoyer un message' : 'Configurer le relais',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            onPressed: onMessage,
          ),
        ],
      ),
    );
  }
}

class _PaperPlane extends CustomPainter {
  const _PaperPlane();

  @override
  void paint(Canvas canvas, Size size) {
    // Keep the folds proportional as the available width changes.
    final scale = size.width / 116;
    canvas.save();
    canvas.translate(0, (size.height - 56 * scale) / 2);
    canvas.scale(scale);
    final trail =
        (Path()
              ..moveTo(3, 35)
              ..cubicTo(30, 59, 49, 18, 30, 23)
              ..cubicTo(11, 28, 29, 68, 64, 34))
            .computeMetrics()
            .first;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0xc9d2dcff)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    for (double d = 0; d < trail.length; d += 7) {
      canvas.drawPath(trail.extractPath(d, d + 2.5), pen);
    }
    final fill = Paint();
    void fold(Offset a, Offset b, Color color) {
      canvas.drawPath(
        Path()
          ..moveTo(109, 4)
          ..lineTo(a.dx, a.dy)
          ..lineTo(b.dx, b.dy)
          ..close(),
        fill..color = color,
      );
    }

    const top = Offset(47, 18);
    const crease = Offset(66, 27);
    const tail = Offset(67, 43);
    const edge = Offset(73, 31);
    const wing = Offset(90, 50);
    fold(top, crease, Colors.white);
    fold(crease, tail, const Color(0xff919bf8));
    fold(tail, edge, const Color(0xffd9d4ff));
    fold(edge, wing, const Color(0xffa4e7ff));
    canvas.drawCircle(const Offset(35, 8), 2.8, fill..color = kidGold);
    canvas.drawCircle(const Offset(107, 40), 2, fill..color = Colors.white);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PaperPlane oldDelegate) => false;
}
