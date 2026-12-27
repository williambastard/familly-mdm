import 'package:material_ui/material_ui.dart';

import 'components.dart';

typedef RowData = Map<Object?, Object?>;

bool managedPlayRequest(RowData item) =>
    item['source'] == 'play' && item['delivery'] == 'managed-play';

// Older Android entries retain their original status when the grant is revoked.
Object? requestStatus(RowData item) =>
    item['withdrawn'] == 'true' || item['withdrawn'] == true
    ? 'withdrawn'
    : item['status'];

List<RowData> rows(Object? value) => (value as List? ?? []).cast<RowData>();

const _statuses = {
  'pending': ('En attente', amber),
  'installed': ('Installée', forest),
  'approved': ('Autorisée', forest),
  'withdrawn': ('Accord retiré', amber),
  'failed': ('Échec', Color(0xff9a3024)),
  'denied': ('Refusée', Color(0xff9a3024)),
};

class MailboxActions extends StatelessWidget {
  const MailboxActions({
    super.key,
    required this.parent,
    this.onImport,
    this.sync,
  });
  final bool parent;
  final VoidCallback? onImport;
  final VoidCallback? sync;

  @override
  Widget build(BuildContext context) {
    final buttons = [
      if (onImport != null)
        _action(
          Icons.mark_email_unread_outlined,
          parent ? 'Recevoir une demande' : 'Recevoir une réponse',
          onImport!,
        ),
      if (sync != null)
        _action(Icons.sync_rounded, 'Synchroniser maintenant', sync!),
    ];
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (buttons.length == 1) return buttons.single;
            final font = MediaQuery.textScalerOf(context).scale(14);
            if (constraints.maxWidth < 104 + 15 * font) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  buttons.first,
                  const Divider(height: 1, indent: 12, endIndent: 12),
                  buttons.last,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: buttons.first),
                const SizedBox(height: 32, child: VerticalDivider(width: 8)),
                Expanded(child: buttons.last),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback action) =>
      TextButton.icon(
        onPressed: action,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: Icon(icon, size: 21),
        label: Text(label, style: const TextStyle(fontSize: 14, height: 1.25)),
      );
}

class AppRequest extends StatelessWidget {
  const AppRequest(
    this.item, {
    super.key,
    this.decide,
    this.share,
    this.openPlay,
    this.limited = false,
    this.checkDelivery,
  });
  final RowData item;
  final void Function(bool)? decide;
  final VoidCallback? share;
  final VoidCallback? openPlay;
  final bool limited;
  final VoidCallback? checkDelivery;

  @override
  Widget build(BuildContext context) {
    final status = requestStatus(item);
    final withdrawn = status == 'withdrawn';
    final (label, color) = _statuses[status] ?? ('Inconnue', amber);
    final play = item['source'] == 'play';
    final managed = managedPlayRequest(item);
    final appStore = item['source'] == 'appstore';
    final unidentified =
        play && (item['packageName'] == '' || item['packageName'] == null);
    final createdAt = item['createdAt'];
    final date = createdAt is int
        ? DateTime.fromMillisecondsSinceEpoch(createdAt)
        : null;
    String two(int value) => value.toString().padLeft(2, '0');
    final renew = item['playAction'] == 'renew';
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                if (item['child'] != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.person_rounded, size: 18, color: indigo),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${item['child']}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: indigo,
                          ),
                        ),
                      ),
                    ],
                  ),
                Container(
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      color: color,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            space,
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: play ? mint : lavender,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    play ? Icons.shop_rounded : Icons.apps_rounded,
                    color: play ? forest : indigo,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        managed
                            ? 'Managed Google Play'
                            : play
                            ? 'Demande Google Play'
                            : '${item['label'] ?? 'Application'}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 18,
                        ),
                      ),
                      if (appStore || !unidentified && play)
                        Text(
                          appStore
                              ? 'Identifiant App Store'
                              : 'Identifiant du package',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                          ),
                        ),
                      if (!unidentified && item['packageName'] != null)
                        Text(
                          '${item['packageName']}',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xff52627b),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            space,
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                if (appStore) ...[
                  if (status == 'pending')
                    const Text(
                      'L’accord permet d’ouvrir la fiche. Le téléchargement se fait dans l’App Store.',
                    ),
                  if (openPlay != null && !withdrawn)
                    TextButton.icon(
                      onPressed: openPlay,
                      icon: const Icon(Icons.open_in_new),
                      label: Text(
                        item['child'] != null
                            ? 'Vérifier la fiche App Store'
                            : 'Installer',
                      ),
                    ),
                ] else if (unidentified)
                  Text(
                    status != 'pending'
                        ? 'Application non identifiée.'
                        : decide != null
                        ? 'Google Play n’a pas identifié l’application. Pour pouvoir l’autoriser, demandez à l’enfant de partager sa fiche avec Familly MDM.'
                        : 'Ton parent a besoin de la fiche. Dans le Play Store, touche Partager puis Familly MDM.',
                  )
                else if (play) ...[
                  if (status == 'pending')
                    const Text(
                      'Après l’accord du parent, l’enfant confirme l’installation dans le Play Store.',
                    ),
                  if (status == 'approved' && item['child'] != null)
                    Text(
                      item['sent'] == true
                          ? 'Accord envoyé. L’enfant peut installer l’application dans le Play Store après synchronisation.'
                          : 'Accord enregistré. En attente de transmission à l’enfant.',
                    ),
                  if (openPlay != null &&
                      !withdrawn &&
                      item['child'] == null &&
                      item['playAction'] == 'open')
                    FilledButton.icon(
                      onPressed: openPlay,
                      icon: const Icon(Icons.download_rounded),
                      label: const Text('Installer'),
                    )
                  else if (openPlay != null && (!withdrawn || renew))
                    TextButton.icon(
                      onPressed: openPlay,
                      icon: Icon(
                        renew ? Icons.refresh_rounded : Icons.open_in_new,
                      ),
                      label: Text(switch (item['playAction']) {
                        'renew' => 'Redemander l’accord',
                        'check' => 'Vérifier les mises à jour sur Google Play',
                        _ => 'Vérifier la fiche dans Google Play',
                      }),
                    ),
                ],
                if (!play && !appStore)
                  const Text(
                    'Ancienne demande de fichier. L’enfant peut refaire sa demande dans Familly avec « Demander sur Google Play ».',
                  ),
                DefaultTextStyle.merge(
                  style: const TextStyle(
                    color: Color(0xff52627b),
                    fontSize: 13,
                  ),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 5,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      if (date != null)
                        Text(
                          '${two(date.day)}/${two(date.month)} à ${two(date.hour)} h ${two(date.minute)}',
                        ),
                    ],
                  ),
                ),
                if (item['message'] case final String message
                    when message.isNotEmpty)
                  Text(message),
                if (!withdrawn &&
                    item['sent'] == true &&
                    !(managed && status == 'approved'))
                  const Text('Réponse transmise au relais.'),
              ],
            ),
            if (decide != null && !withdrawn) ...[
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final refuse = OutlinedButton(
                    onPressed: () => decide!(false),
                    child: const Text('Refuser'),
                  );
                  if (unidentified || !play && !appStore) return refuse;
                  final approve = FilledButton(
                    onPressed: limited ? null : () => decide!(true),
                    child: const Text('Autoriser'),
                  );
                  final font = MediaQuery.textScalerOf(context).scale(15);
                  if (constraints.maxWidth < 76 + 12 * font) {
                    return Column(
                      spacing: 12,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [refuse, approve],
                    );
                  }
                  return Row(
                    spacing: 12,
                    children: [
                      Expanded(child: refuse),
                      Expanded(child: approve),
                    ],
                  );
                },
              ),
            ],
            if (checkDelivery != null && !withdrawn)
              TextButton.icon(
                icon: const Icon(Icons.sync),
                onPressed: checkDelivery,
                label: const Text('Vérifier l’envoi à Google'),
              ),
            if (share != null && !withdrawn)
              TextButton.icon(
                icon: const Icon(Icons.copy_rounded, size: 18),
                onPressed: share,
                label: Text(
                  item['answer'] == null
                      ? 'Transmettre la demande'
                      : 'Transmettre la réponse',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
