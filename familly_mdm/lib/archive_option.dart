import 'package:material_ui/material_ui.dart';

class ArchiveOption extends StatefulWidget {
  const ArchiveOption({
    super.key,
    required this.onChanged,
    required this.devices,
    required this.play,
  });
  final ValueChanged<bool> onChanged;
  final List<String> devices;
  final bool play;

  @override
  State<ArchiveOption> createState() => _ArchiveOptionState();
}

class _ArchiveOptionState extends State<ArchiveOption> {
  late bool enabled = widget.play;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      CheckboxListTile(
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: Text(
          widget.play
              ? 'Sauvegarder sur le serveur familial'
              : 'Sauvegarder et installer sur tous les Android de la famille',
        ),
        subtitle: Text(
          widget.play
              ? 'Après installation dans Google Play, Familly chiffre les APK et leurs mises à jour, sans les données de l’application. Activez cette option uniquement si vous avez le droit de les copier.'
              : 'Je confirme avoir le droit de copier cette application et ses mises à jour et de les installer sur tous les appareils indiqués, y compris ceux des autres enfants.',
        ),
        value: enabled,
        onChanged: (value) {
          setState(() => enabled = value == true);
          widget.onChanged(enabled);
        },
      ),
      if (enabled && widget.play && widget.devices.length > 1)
        Text(
          "Installation automatique sur les autres Android compatibles de cet enfant • ${widget.devices.skip(1).join(' · ')}",
        ),
      if (enabled && !widget.play) ...[
        Text("Appareils concernés • ${widget.devices.join(' · ')}"),
        const Text(
          'Familly enverra les APK chiffrés au relais, sans les données de l’application. Les autres Android gérés compatibles les installeront automatiquement.',
        ),
      ],
    ],
  );
}
