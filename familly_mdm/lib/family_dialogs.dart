import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'family.dart';
import 'pairing.dart';

typedef FamilySetupInput = ({String name, String code, String server});

// The dialog returns a custom family code through the existing input record.
// Valid invitation codes cannot contain this prefix, so the caller can tell a
// custom family creation from joining an existing family.
const familyCreationCodePrefix = 'new-family:';

Future<FamilySetupInput?> familySetupDialog(
  BuildContext context, {
  required bool parent,
  required String server,
  required int existingChildren,
  bool create = false,
  String? previousName,
  Future<bool> Function()? requestCamera,
  required Future<String?> Function(FamilySetupInput) prepare,
}) => showDialog<FamilySetupInput>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _FamilySetup(
    parent: parent,
    create: create,
    server: server,
    existingChildren: existingChildren,
    previousName: previousName,
    requestCamera: requestCamera,
    prepare: prepare,
  ),
);

// Keep the cursor next to the edited character when a separator is inserted.
final _codeFormatter = TextInputFormatter.withFunction((previous, value) {
  if (!value.composing.isCollapsed) return value;
  int offset(int index) =>
      FamilyApi.displayCode(value.text.substring(0, index)).length;
  return TextEditingValue(
    text: FamilyApi.displayCode(value.text),
    selection: value.selection.isValid
        ? TextSelection(
            baseOffset: offset(value.selection.baseOffset),
            extentOffset: offset(value.selection.extentOffset),
          )
        : value.selection,
  );
});

class _FamilySetup extends StatefulWidget {
  const _FamilySetup({
    required this.parent,
    required this.create,
    required this.server,
    required this.existingChildren,
    required this.previousName,
    required this.requestCamera,
    required this.prepare,
  });

  final bool parent;
  final bool create;
  final String server;
  final int existingChildren;
  final String? previousName;
  final Future<bool> Function()? requestCamera;
  final Future<String?> Function(FamilySetupInput) prepare;

  @override
  State<_FamilySetup> createState() => _FamilySetupState();
}

class _FamilySetupState extends State<_FamilySetup> {
  late final name = TextEditingController(text: widget.previousName);
  final code = TextEditingController();
  late final server = TextEditingController(
    text: widget.server.isEmpty ? defaultFamilyServer : widget.server,
  );
  late bool create = widget.parent && widget.create;
  bool showCode = false;
  bool scanning = false;
  bool scanned = false;
  bool advanced = false;
  bool submitting = false;
  bool confirmed = false;
  bool customCodeEnabled = false;
  bool get needsConfirmation => widget.previousName != null && !confirmed;
  String? relayError;
  String? nameError;
  String? codeError;
  String? serverError;

  @override
  void dispose() {
    name.dispose();
    code.dispose();
    server.dispose();
    super.dispose();
  }

  Future<void> scan() async {
    if (scanning || submitting || create) return;
    setState(() => scanning = true);
    final result = await scanPairingCode(
      context,
      PairingCode.family,
      requestCamera: widget.requestCamera,
    );
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    setState(() {
      scanning = false;
      if (result.value case final value?) {
        code.text = value;
        scanned = true;
        showCode = false;
        confirmed = false;
        codeError = null;
        relayError = null;
      } else if (result.error != null) {
        codeError = result.error;
      }
    });
  }

  Future<void> submit() async {
    if (scanning || submitting || needsConfirmation) return;
    String? label, key, address;
    try {
      label = familyName(name.text.trim());
    } on FamilyError catch (error) {
      nameError = error.message;
    }
    try {
      key = create && code.text.trim().isEmpty
          ? ''
          : FamilyApi.checkedCode(code.text);
    } on FamilyError catch (error) {
      codeError = error.message;
    }
    try {
      address = FamilyApi.checkedServer(server.text);
    } on FamilyError catch (error) {
      serverError = error.message;
      advanced = true;
    }
    if (label == null || key == null || address == null) {
      setState(() {});
      return;
    }
    final input = (
      name: label,
      code: create && key.isNotEmpty ? '$familyCreationCodePrefix$key' : key,
      server: address,
    );
    FocusScope.of(context).unfocus();
    setState(() {
      submitting = true;
      relayError = null;
    });
    final error = await widget.prepare(input);
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    if (error != null) {
      setState(() {
        submitting = false;
        relayError = error;
      });
      return;
    }
    Navigator.pop(context, input);
  }

  void switchMode() {
    FocusScope.of(context).unfocus();
    setState(() {
      create = !create;
      confirmed = false;
      scanned = false;
      showCode = false;
      customCodeEnabled = false;
      codeError = null;
      relayError = null;
      code.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.existingChildren;
    final dialog = AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(16),
      title: Text(create ? 'Nouveau code Famille' : 'Rejoindre une famille'),
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              create
                  ? 'Nommez ce téléphone. Vous pouvez choisir le code Famille ou laisser le champ vide pour en générer un.'
                  : widget.parent
                  ? 'Scannez ou saisissez le code d’un autre parent. Ce parent devra valider votre accès.'
                  : 'Sur le téléphone parent, ouvrez Téléphones → Code Famille. '
                        'Scannez le QR code ou saisissez le code ici. Le parent '
                        'validera ce téléphone et choisira ou créera son groupe enfant.',
            ),
            space,
            if (create && count > 0) ...[
              Text(
                count == 1
                    ? 'Les autres parents validés pourront gérer l’appareil enfant déjà associé.'
                    : 'Les autres parents validés pourront gérer les $count appareils enfants déjà associés.',
                style: const TextStyle(
                  color: amber,
                  fontWeight: FontWeight.w600,
                ),
              ),
              space,
            ],
            TextField(
              controller: name,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: create && !advanced
                  ? TextInputAction.done
                  : TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Nom du téléphone',
                hintText: widget.parent
                    ? 'Ex. iPhone de Camille'
                    : 'Ex. Tablette de Lou',
                errorText: nameError,
                errorMaxLines: 3,
              ),
              onChanged: (_) {
                if (nameError != null) setState(() => nameError = null);
              },
              onSubmitted: create && !advanced ? (_) => submit() : null,
            ),
            if (create && !customCodeEnabled)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => customCodeEnabled = true),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Choisir un code Famille personnalisé'),
                ),
              ),
            if (create && customCodeEnabled) ...[
              space,
              TextField(
                controller: code,
                obscureText: !showCode,
                maxLines: showCode ? null : 1,
                keyboardType: TextInputType.visiblePassword,
                textCapitalization: TextCapitalization.characters,
                textInputAction: advanced
                    ? TextInputAction.next
                    : TextInputAction.done,
                inputFormatters: [_codeFormatter],
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                autocorrect: false,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 16),
                decoration: InputDecoration(
                  labelText: 'Code Famille personnalisé (facultatif)',
                  helperText:
                      '20 caractères · Laissez vide pour générer un code.',
                  helperMaxLines: 2,
                  errorText: codeError,
                  errorMaxLines: 3,
                  suffixIcon: IconButton(
                    tooltip: showCode ? 'Masquer le code' : 'Afficher le code',
                    onPressed: () => setState(() => showCode = !showCode),
                    icon: Icon(
                      showCode
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ),
                onChanged: (_) {
                  setState(() {
                    codeError = null;
                    relayError = null;
                  });
                },
                onSubmitted: advanced ? null : (_) => submit(),
              ),
            ],
            if (!create) ...[
              space,
              OutlinedButton.icon(
                onPressed: scanning || submitting ? null : scan,
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(
                  scanned ? 'Scanner à nouveau' : 'Scanner le QR code',
                ),
              ),
              space,
              TextField(
                controller: code,
                obscureText: !showCode,
                maxLines: showCode ? null : 1,
                keyboardType: TextInputType.visiblePassword,
                textCapitalization: TextCapitalization.characters,
                textInputAction: advanced
                    ? TextInputAction.next
                    : TextInputAction.done,
                inputFormatters: [_codeFormatter],
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                autocorrect: false,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 16),
                decoration: InputDecoration(
                  labelText: 'Code Famille',
                  helperText: scanned
                      ? 'Code scanné · Vérifiez le relais sur les deux appareils.'
                      : '20 caractères, avec ou sans tirets',
                  helperMaxLines: 2,
                  errorText: codeError,
                  errorMaxLines: 3,
                  suffixIcon: IconButton(
                    tooltip: showCode ? 'Masquer le code' : 'Afficher le code',
                    onPressed: () => setState(() => showCode = !showCode),
                    icon: Icon(
                      showCode
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ),
                onChanged: (_) {
                  if (scanned || codeError != null || relayError != null) {
                    setState(() {
                      scanned = false;
                      confirmed = false;
                      codeError = null;
                      relayError = null;
                    });
                  }
                },
                onSubmitted: advanced ? null : (_) => submit(),
              ),
            ],
            if (scanned && !advanced)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(server.text, style: const TextStyle(color: forest)),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => advanced = !advanced),
                icon: Icon(advanced ? Icons.expand_less : Icons.expand_more),
                label: const Text('Options avancées'),
              ),
            ),
            if (advanced)
              TextField(
                controller: server,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'Adresse HTTPS du relais',
                  helperText: 'Utilisez le même relais sur tous les appareils.',
                  helperMaxLines: 3,
                  errorText: serverError,
                  errorMaxLines: 3,
                ),
                onChanged: (_) {
                  if (serverError != null || relayError != null) {
                    setState(() {
                      serverError = null;
                      relayError = null;
                    });
                  }
                },
                onSubmitted: (_) => submit(),
              ),
            if (widget.previousName != null)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Remplacer la famille sur ce téléphone'),
                subtitle: Text(
                  create
                      ? 'Les groupes et appareils locaux seront conservés. Les autres parents devront rejoindre la nouvelle famille.'
                      : 'La demande remplacera l’ancienne famille et ses groupes dès son envoi. Les appareils resteront associés à ce téléphone.',
                ),
                value: confirmed,
                onChanged: (value) => setState(() => confirmed = value == true),
              ),
            if (relayError != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  relayError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
              space,
            ],
            if (widget.parent)
              OutlinedButton.icon(
                onPressed: switchMode,
                icon: Icon(create ? Icons.login : Icons.add),
                label: Text(
                  create ? 'J’ai déjà un code' : 'Créer un code Famille',
                  textAlign: TextAlign.center,
                ),
              ),
            if (submitting) ...[space, const LinearProgressIndicator()],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: needsConfirmation || submitting || scanning
              ? null
              : submit,
          child: Text(
            create && code.text.trim().isNotEmpty
                ? 'Créer la famille'
                : create
                ? 'Générer le code'
                : 'Rejoindre',
          ),
        ),
      ],
    );
    return PopScope(
      canPop: !submitting,
      child: AbsorbPointer(absorbing: submitting || scanning, child: dialog),
    );
  }
}

Future<({String name, Set<String> channels})?> familyGroupDialog(
  BuildContext context, {
  String? groupId,
  required Map<String, String> groups,
  required Map<String, String> names,
  required Map<String, String> groupByChannel,
}) => showDialog<({String name, Set<String> channels})>(
  context: context,
  builder: (_) => _FamilyGroup(
    groupId: groupId,
    groups: groups,
    names: names,
    groupByChannel: groupByChannel,
  ),
);

class _FamilyGroup extends StatefulWidget {
  const _FamilyGroup({
    required this.groupId,
    required this.groups,
    required this.names,
    required this.groupByChannel,
  });

  final String? groupId;
  final Map<String, String> groups;
  final Map<String, String> names;
  final Map<String, String> groupByChannel;

  @override
  State<_FamilyGroup> createState() => _FamilyGroupState();
}

class _FamilyGroupState extends State<_FamilyGroup> {
  late final name = TextEditingController(text: widget.groups[widget.groupId]);
  late final selected = <String>{
    if (widget.groupId != null)
      for (final channel in widget.names.keys)
        if (widget.groupByChannel[channel] == widget.groupId) channel,
  };
  String? error;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void submit() {
    try {
      final label = familyName(name.text.trim());
      if (widget.groups.entries.any(
        (group) =>
            group.key != widget.groupId &&
            group.value.toLowerCase() == label.toLowerCase(),
      )) {
        setState(() => error = 'Ce prénom est déjà utilisé.');
        return;
      }
      Navigator.pop(context, (name: label, channels: selected));
    } on FamilyError catch (e) {
      setState(() => error = e.message);
    }
  }

  Widget deviceTile(String channel, String label) {
    final group = widget.groupByChannel[channel];
    final previous = widget.groups[group];
    final checked = selected.contains(channel);
    final subtitle = previous == null
        ? 'Sans groupe'
        : group == widget.groupId
        ? (checked ? null : 'Sera retiré de ce groupe')
        : checked
        ? 'Sera retiré du groupe de $previous'
        : 'Dans le groupe de $previous';
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: checked,
      title: Text(label),
      subtitle: subtitle == null ? null : Text(subtitle),
      onChanged: (value) => setState(() {
        if (value == true) {
          selected.add(channel);
        } else {
          selected.remove(channel);
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.all(16),
    title: Text(
      widget.groupId == null ? 'Ajouter un enfant' : 'Prénom et appareils',
    ),
    content: SizedBox(
      width: 400,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: name,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: 'Prénom de l’enfant',
              errorText: error,
              errorMaxLines: 3,
            ),
            onChanged: (_) {
              if (error != null) setState(() => error = null);
            },
            onSubmitted: (_) => FocusScope.of(context).unfocus(),
          ),
          space,
          if (widget.groupId == null) ...[
            const Text('Le planning démarre à 30 min par jour, modifiable après la création. Une connexion au relais est requise.'),
            space,
          ],
          const Text(
            'Les Android entièrement gérés de cet enfant installent automatiquement les applications Google Play compatibles des autres appareils du groupe. Les données restent sur chaque appareil.',
          ),
          if (widget.names.isEmpty) ...[
            space,
            const Text('Vous pourrez ajouter ses appareils plus tard.'),
          ],
          for (final device in widget.names.entries)
            deviceTile(device.key, device.value),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: submit,
        child: Text(widget.groupId == null ? 'Créer' : 'Enregistrer'),
      ),
    ],
  );
}
