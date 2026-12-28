import 'package:material_ui/material_ui.dart';

import 'requests.dart';
import 'screen_time.dart';
import 'updates.dart';

/// The same controls are used locally and on the remote device card.
class DeviceMaintenance extends StatelessWidget {
  const DeviceMaintenance({
    super.key,
    required this.details,
    required this.guarded,
    required this.autoUpdates,
    required this.onAction,
  });

  final RowData details;
  final bool guarded;
  final bool autoUpdates;
  final ValueChanged<String>? onAction;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: const Text('Maintenance de l’appareil'),
    subtitle: Text('Familly MDM ${details['version']}'),
    children: [
      if (onAction == null)
        const Text('Configurez le relais pour envoyer une commande.'),
      if (details['managedUpdates'] == true && onAction != null)
        AppUpdatePanel(
          appName: 'Familly MDM',
          version: details['version'] as String,
          status: details['appUpdate'] as RowData? ?? const {},
          guarded: guarded,
          owner: true,
          autoUpdates: autoUpdates,
          checking: false,
          onCheck: () => onAction!(guarded ? 'update' : 'check'),
        ),
      if (details['catalog'] case final RowData catalog)
        ExerciseCatalog(
          catalog,
          onRefresh: onAction == null ? null : () => onAction!('catalog'),
        ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.shop_outlined),
        title: const Text('Demandes depuis le Play Store'),
        subtitle: Text(
          details['playClicks'] == true ? 'Service actif sur cet appareil.' : 'À activer dans Espace parent → Cet appareil → Téléphone, puis dans Accessibilité sur cet Android.',
        ),
      ),
      if (details['resetPermission'] == true)
        const ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.admin_panel_settings_outlined),
          title: Text('Autorisation de réinitialisation'),
          subtitle: Text(
            'À confirmer sur cet Android dans Espace parent → Cet appareil → Réglages.',
          ),
        ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.delete_outline),
        title: const Text('Effacer l’historique sur cet appareil'),
        subtitle: const Text('Les demandes en attente seront conservées.'),
        enabled: onAction != null,
        onTap: () => onAction?.call('history'),
      ),
    ],
  );
}
