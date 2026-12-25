import 'package:material_ui/material_ui.dart';

import 'components.dart';

typedef RowData = Map<Object?, Object?>;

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
    this.limited = false,
  });
  final RowData item;
  final void Function(bool)? decide;
  final VoidCallback? share;
  final bool limited;

  @override
  Widget build(BuildContext context) {
    final (label, color) = _statuses[item['status']] ?? ('Inconnue', amber);
    final date = DateTime.fromMillisecondsSinceEpoch(item['createdAt'] as int);
    String two(int value) => value.toString().padLeft(2, '0');
    final time =
        '${two(date.day)}/${two(date.month)} à ${two(date.hour)} h ${two(date.minute)}';
    final size = ((item['size'] as int) / (1024 * 1024))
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
                        '${item['label']}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                        ),
                      ),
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
            if (item['sent'] == true)
              const Text('Réponse transmise au relais.'),
            if (decide != null) ...[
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
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: limited ? null : () => decide!(true),
                      child: const Text('Autoriser'),
                    ),
                  ),
                ],
              ),
            ],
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
