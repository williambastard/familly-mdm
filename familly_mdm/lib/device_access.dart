import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'requests.dart';

String accessLabel(RowData device) {
  final blocked = device['accessBlocked'] == true;
  if (device['accessPending'] == true) {
    return blocked ? 'Blocage en attente' : 'Déblocage en attente';
  }
  return blocked ? 'Accès bloqué' : 'Aucun blocage parental';
}

class DevicePicker extends StatefulWidget {
  const DevicePicker({
    super.key,
    required this.devices,
    required this.title,
    required this.action,
    this.description,
    this.initialChannel,
  });

  final List<RowData> devices;
  final String title;
  final String action;
  final String? description;
  final String? initialChannel;

  @override
  State<DevicePicker> createState() => _DevicePickerState();
}

class _DevicePickerState extends State<DevicePicker> {
  late final selected = <String>{?widget.initialChannel};

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.description case final description?) ...[
            Text(description),
            const SizedBox(height: 8),
          ],
          for (final device in widget.devices)
            CheckboxListTile(
              key: ValueKey(device['channel']),
              contentPadding: EdgeInsets.zero,
              title: Text(device['name'] as String),
              subtitle: widget.description == null
                  ? null
                  : Text(accessLabel(device)),
              value: selected.contains(device['channel']),
              onChanged: (value) => setState(() {
                final channel = device['channel'] as String;
                if (value == true) {
                  selected.add(channel);
                } else {
                  selected.remove(channel);
                }
              }),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: selected.isEmpty
            ? null
            : () => Navigator.pop(context, selected.toList()),
        child: Text(widget.action),
      ),
    ],
  );
}

class AccessActions extends StatelessWidget {
  const AccessActions({
    super.key,
    required this.devices,
    required this.onChange,
  });

  final List<RowData> devices;
  final ValueChanged<bool> onChange;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FilledButton.icon(
        onPressed: () => onChange(true),
        icon: const Icon(Icons.phonelink_lock_rounded),
        label: const Text('Bloquer l’accès'),
      ),
      if (devices.any((device) => device['accessBlocked'] == true)) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => onChange(false),
          icon: const Icon(Icons.lock_open_rounded),
          label: const Text('Rétablir l’accès'),
        ),
      ],
      space,
    ],
  );
}
