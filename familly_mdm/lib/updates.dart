import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'requests.dart';

class LastCheck extends StatelessWidget {
  const LastCheck(this.status, {super.key});
  final RowData status;

  @override
  Widget build(BuildContext context) {
    final checkedAt = status['checkedAt'] as int? ?? 0;
    final failed = status['failed'] == true;
    if (checkedAt == 0) {
      return Text(failed ? 'Échec de la vérification.' : 'Jamais vérifiée.');
    }
    final date = DateTime.fromMillisecondsSinceEpoch(checkedAt);
    String two(int value) => value.toString().padLeft(2, '0');
    final label = failed ? 'Échec de la vérification' : 'Dernière vérification';
    return Text(
      '$label le ${two(date.day)}/${two(date.month)}/${date.year} '
      'à ${date.hour} h ${two(date.minute)}.',
      style: failed ? const TextStyle(color: amber) : null,
    );
  }
}

class AutomaticUpdatesTile extends StatelessWidget {
  const AutomaticUpdatesTile({
    super.key,
    required this.allowed,
    required this.onChanged,
    this.pending = false,
    this.protected = true,
    this.remote = false,
  });

  final bool allowed;
  final bool pending;
  final bool protected;
  final bool remote;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: remote ? EdgeInsets.zero : null,
    title: const Text('Mises à jour automatiques'),
    subtitle: Text(
      [
        if (pending) 'En attente de confirmation du téléphone.',
        if (remote && onChanged == null)
          'Configurez le relais familial.'
        else if (!protected)
          'Activez le contrôle des installations pour appliquer ce choix.'
        else if (!allowed)
          'Les mises à jour automatiques seront bloquées, y compris pour les applications Google et Familly MDM. '
              'Celles déjà lancées peuvent se terminer.'
        else
          'Pendant la charge, écran éteint, les boutiques peuvent mettre à jour les applications installées, y compris les applications Google. '
              'Familly tente de suspendre toute nouvelle application non autorisée après son installation. '
              'Ce choix permet aussi les mises à jour de Familly MDM.',
      ].join('\n'),
    ),
    value: allowed,
    onChanged: onChanged,
  );
}

class AppUpdatePanel extends StatelessWidget {
  const AppUpdatePanel({
    super.key,
    required this.version,
    required this.status,
    required this.owner,
    required this.guarded,
    required this.autoUpdates,
    required this.checking,
    required this.onCheck,
  });

  final String version;
  final RowData status;
  final bool owner;
  final bool guarded;
  final bool autoUpdates;
  final bool checking;
  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context) {
    final available = status['availableVersion'] as String? ?? '';
    final checked = (status['checkedAt'] as int? ?? 0) > 0;
    return Panel(
      child: ListTile(
        leading: const Icon(Icons.system_update, color: forest),
        title: Text('Familly MDM $version'),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Vérification automatique toutes les heures.'),
            Text(
              !owner
                  ? 'Installation manuelle de l’APK.'
                  : !guarded
                  ? 'Installation en pause tant que le contrôle des installations est désactivé.'
                  : autoUpdates
                  ? 'Installation automatique des mises à jour signées.'
                  : 'Installation sur votre demande uniquement.',
            ),
            if (checked) ...[
              const SizedBox(height: 8),
              if (status['failed'] != true)
                Text(
                  available.isEmpty
                      ? 'Familly MDM est à jour.'
                      : 'Mise à jour disponible · $available',
                  style: const TextStyle(
                    color: forest,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              LastCheck(status),
            ],
            TextButton.icon(
              onPressed: checking ? null : onCheck,
              icon: checking
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
              label: Text(
                checking
                    ? (owner && guarded
                          ? 'Mise à jour en cours…'
                          : 'Vérification en cours…')
                    : (owner && guarded
                          ? 'Forcer la mise à jour de Familly MDM'
                          : 'Vérifier les mises à jour'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
