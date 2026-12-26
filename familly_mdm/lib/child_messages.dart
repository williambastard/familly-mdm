import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'requests.dart';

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
    final selected = widget.devices
        .where((item) => item['channel'] == recipient)
        .firstOrNull;
    final length = input.text.runes.length;
    return PopScope(
      canPop: !sending,
      child: AlertDialog(
        backgroundColor: paper,
        scrollable: true,
        insetPadding: const EdgeInsets.all(16),
        title: const Text('Message à l’écran'),
        content: SizedBox(
          width: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.devices.length == 1)
                Row(
                  children: [
                    const Icon(Icons.smartphone_rounded, color: forest),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.devices.single['name'] as String,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: recipient,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Téléphone destinataire',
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
              const SizedBox(height: 10),
              Text(
                selected?['platform'] == 'ios'
                    ? 'Le message apparaîtra dans Familly dès la prochaine synchronisation de l’iPhone.'
                    : 'L’enfant verra le message dans Familly ou par-dessus l’application en cours si le téléphone le permet.',
              ),
              space,
              TextField(
                controller: input,
                enabled: !sending,
                minLines: 3,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() => error = null),
                decoration: InputDecoration(
                  labelText: 'Votre message',
                  alignLabelWithHint: true,
                  hintText: 'Je viens te chercher à 17 h.',
                  counterText: '$length / 280',
                  errorText: length > 280 ? '280 caractères maximum' : null,
                ),
              ),
              if (input.text.isEmpty)
                Wrap(
                  spacing: 6,
                  children: [
                    for (final text in [
                      'À table !',
                      'Appelle-moi',
                      'Je suis là',
                    ])
                      ActionChip(
                        label: Text(text),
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
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: sending ? null : () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton.icon(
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
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Colors.white,
    insetPadding: const EdgeInsets.all(18),
    scrollable: true,
    title: Text(
      history
          ? 'Mes notifications'
          : items.length > 1
          ? '${items.length} nouvelles notifications'
          : _noticeStyle(items.single).title,
    ),
    content: SizedBox(
      width: 390,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in items) ...[
            if (item != items.first) space,
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: mint,
                  foregroundColor: forest,
                  child: Icon(_noticeStyle(item).icon),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (history || items.length > 1)
                        Text(
                          _noticeStyle(item).title,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      Text(
                        _date(item['issued'] as int),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: paper,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  item['text'] as String,
                  style: TextStyle(
                    fontSize: history ? 17 : 20,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: Text(history ? 'Fermer' : 'J’ai lu'),
      ),
    ],
  );
}

({String title, IconData icon}) _noticeStyle(RowData item) =>
    switch (item['kind']) {
      'approved' => (
        title: 'Demande acceptée',
        icon: Icons.check_circle_outline_rounded,
      ),
      'denied' => (
        title: 'Demande refusée',
        icon: Icons.do_not_disturb_alt_rounded,
      ),
      'failed' => (
        title: 'Installation impossible',
        icon: Icons.error_outline_rounded,
      ),
      _ => (
        title: 'Message de ton parent',
        icon: Icons.chat_bubble_outline_rounded,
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
  final VoidCallback onNotifications;

  @override
  Widget build(BuildContext context) {
    final count = devices == 1
        ? '1 téléphone associé'
        : '$devices téléphones associés';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: forest,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 14, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.family_restroom_rounded,
                  color: mint,
                  size: 32,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    count,
                    style: const TextStyle(
                      fontSize: 19,
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (online)
                  IconButton(
                    tooltip: notifications
                        ? 'Réglages des notifications'
                        : 'Activer les notifications des demandes',
                    onPressed: onNotifications,
                    color: mint,
                    icon: Icon(
                      notifications
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_off_outlined,
                    ),
                  ),
              ],
            ),
            if (!online)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Activez le relais familial pour envoyer des messages à distance.',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: mint,
                foregroundColor: forest,
              ),
              icon: Icon(
                online
                    ? Icons.chat_bubble_outline_rounded
                    : Icons.cloud_outlined,
                size: 20,
              ),
              label: Text(
                online ? 'Envoyer un message' : 'Configurer le relais',
              ),
              onPressed: onMessage,
            ),
          ],
        ),
      ),
    );
  }
}
