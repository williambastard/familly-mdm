import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'requests.dart';

String? installPackage(String raw) {
  var name = raw.trim();
  if (name.startsWith('https://')) {
    final url = Uri.tryParse(name);
    if (url == null ||
        url.authority != 'play.google.com' ||
        url.path != '/store/apps/details' ||
        url.hasFragment ||
        url.queryParametersAll['id']?.length != 1) {
      return null;
    }
    name = url.queryParameters['id']!;
  }
  if (name.length > 255 ||
      !RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$')
          .hasMatch(name) ||
      const {
        'org.familly.mdm',
        'org.familly.mdm.parent',
        'com.android.vending',
        'com.google.android.gms',
        'com.google.android.apps.work.clouddpc',
      }.contains(name)) {
    return null;
  }
  return name;
}

class InstallDialog extends StatefulWidget {
  const InstallDialog({
    super.key,
    required this.devices,
    required this.apps,
    this.allowed,
  });
  final List<RowData> devices;
  final List<RowData> apps;
  final Set<String>? allowed;
  @override
  State<InstallDialog> createState() => _InstallDialogState();
}

class _InstallDialogState extends State<InstallDialog> {
  late RowData target = widget.devices.first;
  bool all = false;

  List<String> missing(String name) => [
    for (final device in all ? widget.devices : [target])
      if (!rows(device['apps']).any((item) => item['packageName'] == name))
        device['channel'] as String,
  ];
  final package = TextEditingController();
  final url = TextEditingController();
  final digest = TextEditingController();
  bool apk = false;
  String? error;

  @override
  void dispose() {
    package.dispose();
    url.dispose();
    digest.dispose();
    super.dispose();
  }

  String? validate() {
    final name = installPackage(package.text);
    if (name == null) {
      return 'Vérifiez le lien Google Play ou le nom du paquet.';
    }
    if (widget.allowed?.contains(name) == false) {
      return 'Ajoutez ce paquet aux applications autorisées de l’enfant.';
    }
    if (missing(name).isEmpty) {
      return all
          ? 'Déjà installée sur tous les appareils.'
          : 'Déjà installée sur cet appareil.';
    }
    if (apk) {
      final uri = Uri.tryParse(url.text.trim());
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasFragment ||
          uri.port != 443 ||
          uri.toString().length > 2048) {
        return 'Adresse HTTPS directe requise.';
      }
      if (!RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(digest.text.trim())) {
        return 'Empreinte SHA-256 de 64 caractères requise.';
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final available = <String, String>{
      for (final app in widget.apps)
        if (missing(app['packageName'] as String).isNotEmpty &&
            app['blocked'] != true &&
            widget.allowed?.contains(app['packageName']) != false)
          app['packageName'] as String: app['label'] as String,
    };
    return AlertDialog(
      insetPadding: const EdgeInsets.all(14),
      scrollable: true,
      title: const Text('Installer à distance'),
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.devices.length > 1)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Installer sur tous ses appareils'),
                subtitle: Text(
                  widget.devices.map((d) => d['name']).join(' · '),
                ),
                value: all,
                onChanged: (v) => setState(() {
                  all = v == true;
                  error = null;
                }),
              ),
            if (widget.devices.length == 1)
              Text(
                target['name'] as String,
                style: Theme.of(context).textTheme.titleMedium,
              )
            else if (!all)
              DropdownButton<RowData>(
                value: target,
                isExpanded: true,
                items: [
                  for (final device in widget.devices)
                    DropdownMenuItem(
                      value: device,
                      child: Text(
                        device['name'] as String,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() {
                  target = v!;
                  error = null;
                }),
              ),
            if (available.isNotEmpty) ...[
              const SectionTitle('Sur ses autres appareils'),
              Wrap(
                spacing: 6,
                children: [
                  for (final item in available.entries)
                    ActionChip(
                      label: Text(item.value),
                      onPressed: () => setState(() {
                        package.text = item.key;
                        error = null;
                        apk = false;
                      }),
                    ),
                ],
              ),
            ],
            space,
            TextField(
              controller: package,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Lien Google Play ou paquet',
                hintText: 'org.exemple.jeu',
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Utiliser un APK vérifié'),
              value: apk,
              onChanged: (v) => setState(() {
                apk = v;
                error = null;
              }),
            ),
            if (apk) ...[
              const Text(
                'Utilisez un APK unique de l’éditeur et vérifiez son empreinte avant l’envoi. L’installation sera automatique si Android l’accepte.',
              ),
              space,
              TextField(
                controller: url,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Adresse HTTPS de l’APK',
                ),
              ),
              space,
              TextField(
                controller: digest,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'SHA-256 du fichier',
                ),
              ),
            ] else
              const Text(
                'Installation automatique si une copie compatible est disponible dans la famille. Sinon, l’enfant reçoit la fiche autorisée et termine dans Google Play.',
              ),
            if (error != null) ...[
              space,
              Text(error!, style: const TextStyle(color: amber)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () {
            final issue = validate();
            if (issue != null) {
              setState(() => error = issue);
              return;
            }
            Navigator.pop(context, <String, Object?>{
              if (all)
                'channels': missing(installPackage(package.text)!)
              else
                'channel': target['channel'],
              'packageName': installPackage(package.text),
              if (apk) ...{
                'url': url.text.trim(),
                'sha256': digest.text.trim().toLowerCase(),
              },
            });
          },
          child: Text(all ? 'Envoyer à tous' : 'Envoyer'),
        ),
      ],
    );
  }
}
