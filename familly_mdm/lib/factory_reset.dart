import 'package:material_ui/material_ui.dart';

class FactoryResetTile extends StatelessWidget {
  const FactoryResetTile({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    enabled: onTap != null,
    leading: const Icon(Icons.phonelink_erase_rounded),
    iconColor: Theme.of(context).colorScheme.error,
    textColor: Theme.of(context).colorScheme.error,
    title: const Text('Réinitialiser le téléphone'),
    subtitle: Text(
      onTap == null
          ? 'Android n’a pas accordé à Familly le droit de réinitialiser cet appareil.'
          : 'Effacer les données et rétablir les paramètres d’usine.',
    ),
    onTap: onTap,
  );
}

class FactoryResetDialog extends StatefulWidget {
  const FactoryResetDialog({super.key, this.deviceName});

  final String? deviceName;

  @override
  State<FactoryResetDialog> createState() => _FactoryResetDialogState();
}

class _FactoryResetDialogState extends State<FactoryResetDialog> {
  final password = TextEditingController();
  final confirmation = TextEditingController();

  @override
  void dispose() {
    password.dispose();
    confirmation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remote = widget.deviceName != null;
    final colors = Theme.of(context).colorScheme;
    final ready = password.text.isNotEmpty && confirmation.text == 'EFFACER';
    return AlertDialog(
      scrollable: true,
      title: Text(
        remote
            ? 'Réinitialiser « ${widget.deviceName} » ?'
            : 'Réinitialiser ce téléphone ?',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Android effacera définitivement les photos, fichiers, comptes et '
            'applications de ce téléphone. Sauvegardez vos données avant de '
            'continuer. Il faudra configurer le téléphone à nouveau.',
          ),
          const SizedBox(height: 12),
          Text(
            remote
                ? 'L’effacement commencera dès réception. La commande expire '
                      'après 5 minutes et ne peut pas être annulée.'
                : 'L’effacement commencera dès la confirmation.',
            style: TextStyle(color: colors.error, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: password,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: 'Mot de passe administrateur',
              helperText: remote ? 'Du téléphone parent' : 'De ce téléphone',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: confirmation,
            enableSuggestions: false,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Saisissez EFFACER'),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          onPressed: ready
              ? () => Navigator.pop(context, {
                  'password': password.text,
                  'confirmation': confirmation.text,
                })
              : null,
          child: const Text('Tout effacer'),
        ),
      ],
    );
  }
}
