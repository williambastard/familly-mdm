import 'package:material_ui/material_ui.dart';

import 'components.dart';

typedef RowData = Map<Object?, Object?>;

bool managedPlayRequest(RowData item) =>
    item['source'] == 'play' && item['delivery'] == 'managed-play';

bool fdroidRequest(RowData item) =>
    item['source'] == null && item['apkOrigin'] == 'fdroid';

List<RowData> rows(Object? value) => (value as List? ?? []).cast<RowData>();

const _statuses = {
  'pending': ('En attente', amber),
  'installing': ('Installation en cours', forest),
  'installed': ('Installée', forest),
  'approved': ('Autorisée', forest),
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
    if (buttons.length == 1 ||
        MediaQuery.textScalerOf(context).scale(14) > 18) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: buttons,
      );
    }
    return Row(
      children: [
        Expanded(child: buttons.first),
        const SizedBox(height: 32, child: VerticalDivider(width: 14)),
        Expanded(child: buttons.last),
      ],
    );
  }

  Widget _action(IconData icon, String label, VoidCallback action) =>
      TextButton.icon(
        onPressed: action,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: Icon(icon, size: 21),
        label: Text(label, style: const TextStyle(fontSize: 13.5, height: 1.2)),
      );
}

class AppRequest extends StatelessWidget {
  const AppRequest(
    this.item, {
    super.key,
    this.decide,
    this.share,
    this.openPlay,
    this.installArchive,
    this.checkDelivery,
    this.limited = false,
  });
  final RowData item;
  final void Function(bool)? decide;
  final VoidCallback? share;
  final VoidCallback? openPlay;
  final VoidCallback? installArchive;
  final VoidCallback? checkDelivery;
  final bool limited;

  @override
  Widget build(BuildContext context) {
    final (label, color) = _statuses[item['status']] ?? ('Inconnue', amber);
    final play = item['source'] == 'play';
    final managed = managedPlayRequest(item);
    final appStore = item['source'] == 'appstore';
    final unidentified = play && item['packageName'] == '';
    final date = DateTime.fromMillisecondsSinceEpoch(item['createdAt'] as int);
    String two(int value) => value.toString().padLeft(2, '0');
    final time =
        '${two(date.day)}/${two(date.month)} à ${two(date.hour)} h ${two(date.minute)}';
    final size = play || appStore
        ? ''
        : ((item['size'] as int) / (1024 * 1024))
              .toStringAsFixed(2)
              .replaceAll('.', ',');
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (item['child'] != null) ...[
                  const Icon(Icons.person_rounded, size: 18, color: indigo),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '${item['child']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: indigo,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Align(
                    alignment: item['child'] != null
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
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
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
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
                    children: [
                      Text(
                        managed
                            ? 'Managed Google Play'
                            : play
                            ? 'Demande Google Play'
                            : '${item['label']}',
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
                      if (!unidentified)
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
            const SizedBox(height: 12),
            if (appStore) ...[
              if (item['status'] == 'pending')
                const Text(
                  'L’accord permet d’ouvrir la fiche. Le téléchargement se fait dans l’App Store.',
                ),
              if (openPlay != null)
                TextButton.icon(
                  onPressed: openPlay,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(
                    item['child'] != null
                        ? 'Vérifier la fiche App Store'
                        : 'Ouvrir dans l’App Store',
                  ),
                ),
            ] else if (unidentified)
              Text(
                item['status'] != 'pending'
                    ? 'Tentative Google Play'
                    : decide != null
                    ? 'Clic sur « Installer » dans le Play Store. Pour autoriser l’application, demandez à l’enfant de partager sa fiche avec Familly MDM.'
                    : 'Dans le Play Store, partage la fiche avec Familly MDM pour demander l’accord.',
              )
            else if (play) ...[
              if (managed && item['status'] == 'pending')
                const Text(
                  'Après accord, Google Play installera automatiquement cette application sur l’appareil géré.',
                )
              else if (managed &&
                  item['status'] == 'approved' &&
                  item['child'] != null)
                Text(
                  item['sent'] == true
                      ? 'Le relais a reçu l’accord. Le téléphone de l’enfant confirmera l’installation dans son historique.'
                      : 'Accord enregistré sur ce téléphone. Synchronisez à nouveau pour lancer l’installation.',
                )
              else if (!managed && item['status'] == 'pending')
                const Text(
                  'Après accord, si un téléchargement est nécessaire, la fiche s’ouvre sur le téléphone de l’enfant. Il reste à toucher « Installer ».',
                )
              else if (!managed &&
                  item['status'] == 'approved' &&
                  item['child'] != null)
                const Text(
                  'Accord donné. Si un téléchargement est nécessaire, l’enfant peut toucher « Installer » dans Google Play.',
                ),
              if (openPlay != null &&
                  item['child'] == null &&
                  item['playAction'] == 'open' &&
                  installArchive == null)
                FilledButton.icon(
                  onPressed: openPlay,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Installer'),
                )
              else if (openPlay != null)
                TextButton.icon(
                  onPressed: openPlay,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(switch (item['playAction']) {
                    'renew' => 'Redemander l’accord',
                    'open' => 'Ouvrir Google Play',
                    'check' => 'Vérifier les mises à jour sur Google Play',
                    _ => 'Vérifier la fiche dans Google Play',
                  }),
                ),
            ],
            if (item['archiveMessage'] case final String message) Text(message),
            if (installArchive != null)
              FilledButton.icon(
                onPressed: installArchive,
                icon: const Icon(Icons.download_rounded),
                label: Text(
                  item['archiveAction'] == 'update'
                      ? 'Installer la mise à jour'
                      : 'Installer',
                ),
              ),
            if (fdroidRequest(item))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  item['status'] == 'pending'
                      ? 'APK F-Droid vérifié et prêt. Installation automatique dès l’accord du parent.'
                      : 'Source du fichier · F-Droid',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            DefaultTextStyle.merge(
              style: const TextStyle(color: Color(0xff52627b), fontSize: 13),
              child: Wrap(
                spacing: 12,
                runSpacing: 5,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  if (!play && !appStore)
                    Text('Version ${item['version']}  ·  $size Mio'),
                  Text(time),
                ],
              ),
            ),
            if ((item['message'] as String? ?? '').isNotEmpty)
              Text('${item['message']}'),
            if (item['sent'] == true &&
                !(managed && item['status'] == 'approved'))
              const Text('Réponse transmise au relais.'),
            if (decide != null) ...[
              if (!play && !appStore)
                ExpansionTile(
                  title: const Text(
                    'Empreintes SHA-256',
                    style: TextStyle(fontSize: 14),
                  ),
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 12),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Fichier\n${item['sha256']}\n\nCertificat de signature\n${item['signerSha256']}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => decide!(false),
                      child: const Text('Refuser'),
                    ),
                  ),
                  if (!unidentified) const SizedBox(width: 10),
                  if (!unidentified)
                    Expanded(
                      child: FilledButton(
                        onPressed: limited ? null : () => decide!(true),
                        child: const Text('Autoriser'),
                      ),
                    ),
                ],
              ),
            ],
            if (checkDelivery != null)
              TextButton.icon(
                icon: const Icon(Icons.sync),
                onPressed: checkDelivery,
                label: const Text('Vérifier l’envoi à Google'),
              ),
            if (share != null)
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
