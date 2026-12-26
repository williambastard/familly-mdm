import 'package:material_ui/material_ui.dart';

class ArchiveOption extends StatefulWidget {
  const ArchiveOption({
    super.key,
    required this.onChanged,
    required this.devices,
  });
  final ValueChanged<bool> onChanged;
  final List<String> devices;

  @override
  State<ArchiveOption> createState() => _ArchiveOptionState();
}

class _ArchiveOptionState extends State<ArchiveOption> {
  bool enabled = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      CheckboxListTile(
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: const Text(
          'Sauvegarder et installer sur tous les Android de la famille',
        ),
        subtitle: const Text(
          'Je confirme avoir le droit de copier cette application et ses mises à jour et de les installer sur tous les appareils indiqués, y compris ceux des autres enfants.',
        ),
        value: enabled,
        onChanged: (value) {
          setState(() => enabled = value == true);
          widget.onChanged(enabled);
        },
      ),
      if (enabled) ...[
        Text("Appareils concernés • ${widget.devices.join(' · ')}"),
        const Text(
          'Familly enverra les APK chiffrés au relais, sans les données de l’application. Les autres Android gérés compatibles les installeront automatiquement.',
        ),
      ],
    ],
  );
}
