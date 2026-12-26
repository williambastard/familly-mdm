import 'package:material_ui/material_ui.dart';

import 'components.dart';

typedef RowData = Map<Object?, Object?>;

bool managedPlayRequest(RowData item) =>
    item['source'] == 'play' && item['delivery'] == 'managed-play';

List<RowData> rows(Object? value) => (value as List? ?? []).cast<RowData>();

const _statuses = {
  'pending': ('En attente', amber),
  'installing': ('Installation en cours', forest),
  'installed': ('Installée', forest),
  'approved': ('Autorisée', forest),
  'failed': ('Échec', Color(0xff9a3024)),
  'denied': ('Refusée', Color(0xff9a3024)),
};

class AppRequest extends StatelessWidget {
  const AppRequest(
    this.item, {
    super.key,
    this.decide,
    this.share,
    this.openPlay,
    this.checkDelivery,
    this.limited = false,
  });
  final RowData item;
  final void Function(bool)? decide;
  final VoidCallback? share;
  final VoidCallback? openPlay;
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
            if (item['child'] != null) ...[
              Text(
                '${item['child']}',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: forest,
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                const CircleAvatar(
                  backgroundColor: paper,
                  foregroundColor: forest,
                  child: Icon(Icons.apps_rounded),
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
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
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
                          style: const TextStyle(fontSize: 13),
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
                  'Après accord, Android tentera de restaurer cette application. Un nouveau téléchargement nécessite Google Play.',
                )
              else if (!managed &&
                  item['status'] == 'approved' &&
                  item['child'] != null)
                const Text(
                  'Accord donné. Si Android ne peut pas restaurer cette application, terminez son installation dans Google Play sur le téléphone de l’enfant.',
                ),
              if (openPlay != null)
                TextButton.icon(
                  onPressed: openPlay,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(
                    item['status'] == 'approved' && item['child'] == null
                        ? 'Continuer l’installation'
                        : 'Vérifier la fiche dans Google Play',
                  ),
                ),
            ] else
              Text('Version ${item['version']}  ·  $size Mio'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                Text(
                  label,
                  style: TextStyle(color: color, fontWeight: FontWeight.bold),
                ),
                Text(time),
              ],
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
