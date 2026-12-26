import 'package:material_ui/material_ui.dart';

class ArchiveOption extends StatefulWidget {
  const ArchiveOption({
    super.key,
    required this.onChanged,
    required this.devices,
    required this.otherDevices,
  });
  final void Function(bool enabled, bool all) onChanged;
  final List<String> devices;
  final List<String> otherDevices;

  @override
  State<ArchiveOption> createState() => _ArchiveOptionState();
}

class _ArchiveOptionState extends State<ArchiveOption> {
  bool enabled = false;
  bool all = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      CheckboxListTile(
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: const Text('Sauvegarder et synchroniser cette application'),
        subtitle: const Text(
          'Je dispose des droits de copie et de réinstallation. Familly sauvegardera les fichiers APK chiffrés et leurs mises à jour sur le relais, sans les données de l’application.',
        ),
        value: enabled,
        onChanged: (value) {
          setState(() {
            enabled = value == true;
            all = false;
          });
          widget.onChanged(enabled, all);
        },
      ),
      if (enabled) ...[
        Text("Appareils concernés • ${widget.devices.join(' · ')}"),
        if (widget.otherDevices.isNotEmpty)
          CheckboxListTile(
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            title: const Text('Inclure tous les autres Android de la famille'),
            subtitle: Text(widget.otherDevices.join(' · ')),
            value: all,
            onChanged: (value) {
              setState(() => all = value == true);
              widget.onChanged(enabled, all);
            },
          ),
        const Text('Les autres appareils gérés compatibles installeront automatiquement la sauvegarde.'),
      ],
    ],
  );
}
