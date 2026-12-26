import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'family.dart';

Future<({String name, String code, String server})?> familySetupDialog(
  BuildContext context, {
  required bool parent,
  required String server,
  required int existingChildren,
}) => showDialog<({String name, String code, String server})>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _FamilySetup(
    parent: parent,
    server: server,
    existingChildren: existingChildren,
  ),
);

// Keep the cursor next to the edited character when a separator is inserted.
final _codeFormatter = TextInputFormatter.withFunction((previous, value) {
  if (!value.composing.isCollapsed) return value;
  String format(String input) => input
      .replaceAll(RegExp(r'[\s-]'), '')
      .toUpperCase()
      .replaceAllMapped(RegExp(r'.{4}(?=.)'), (m) => '${m[0]}-');
  int offset(int index) => format(value.text.substring(0, index)).length;
  return TextEditingValue(
    text: format(value.text),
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
    required this.server,
    required this.existingChildren,
  });

  final bool parent;
  final String server;
  final int existingChildren;

  @override
  State<_FamilySetup> createState() => _FamilySetupState();
}

class _FamilySetupState extends State<_FamilySetup> {
  final name = TextEditingController();
  final code = TextEditingController();
  late final server = TextEditingController(
    text: widget.server.isEmpty ? defaultFamilyServer : widget.server,
  );
  bool create = false;
  bool showCode = false;
  bool advanced = false;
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

  void submit() {
    String? label, key, address;
    try {
      label = familyName(name.text.trim());
    } on FamilyError catch (error) {
      nameError = error.message;
    }
    try {
      key = create ? '' : FamilyApi.checkedCode(code.text);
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
    Navigator.pop(context, (name: label, code: key, server: address));
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.existingChildren;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(16),
      title: Text(create ? 'Créer une famille' : 'Rejoindre une famille'),
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              create
                  ? 'Un code Famille sera créé sur ce téléphone. Saisissez-le sur chaque autre appareil de la famille.'
                  : widget.parent
                  ? 'Saisissez le code Famille du téléphone parental. Un parent déjà membre devra valider votre accès.'
                  : 'Saisissez le code Famille du téléphone parental. Un parent devra ensuite attribuer cet appareil à un enfant.',
            ),
            if (widget.parent)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    create = !create;
                    showCode = false;
                    codeError = null;
                    code.clear();
                  }),
                  icon: Icon(create ? Icons.login : Icons.add),
                  label: Text(
                    create ? 'Rejoindre une famille' : 'Créer une famille',
                  ),
                ),
              )
            else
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
            if (!create) ...[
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
                  helperText: '20 caractères, avec ou sans tirets',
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
                  if (codeError != null) setState(() => codeError = null);
                },
                onSubmitted: advanced ? null : (_) => submit(),
              ),
            ],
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
                  if (serverError != null) setState(() => serverError = null);
                },
                onSubmitted: (_) => submit(),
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
          onPressed: submit,
          child: Text(create ? 'Créer' : 'Rejoindre'),
        ),
      ],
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
      widget.groupId == null ? 'Ajouter un enfant' : 'Modifier le groupe',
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
          const Text(
            'Regroupez ses appareils pour répondre en une fois aux demandes d’installation identiques.',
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
