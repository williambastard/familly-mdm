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
  String? reconnectName,
  String? previousName,
  Future<bool> Function()? requestCamera,
  required Future<String?> Function(FamilySetupInput) prepare,
}) => showDialog<FamilySetupInput>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _FamilySetup(
    parent: parent,
    create: create,
    reconnectName: reconnectName,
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
    required this.reconnectName,
    required this.server,
    required this.existingChildren,
    required this.previousName,
    required this.requestCamera,
    required this.prepare,
  });

  final bool parent;
  final bool create;
  final String? reconnectName;
  final String server;
  final int existingChildren;
  final String? previousName;
  final Future<bool> Function()? requestCamera;
  final Future<String?> Function(FamilySetupInput) prepare;

  @override
  State<_FamilySetup> createState() => _FamilySetupState();
}

class _FamilySetupState extends State<_FamilySetup> {
  late final name = TextEditingController(
    text: widget.reconnectName ?? widget.previousName,
  );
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
      title: Text(
        widget.reconnectName != null
            ? 'Retrouver ma famille'
            : create
            ? 'Nouveau code Famille'
            : 'Rejoindre une famille',
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.reconnectName != null
                  ? 'Le relais ne reconnaît plus le code enregistré sur cet appareil. '
                        'Sur le téléphone parent, ouvrez Téléphones → Code Famille. '
                        'Scannez le QR et faites valider cet accès parent. '
                        'Si la famille connaît déjà cet appareil, son code Famille sera actualisé sans modifier les profils.'
                  : create
                  ? 'Nommez ce téléphone. Vous pouvez choisir le code Famille ou laisser le champ vide pour en générer un.'
                  : widget.parent
                  ? 'Scannez ou saisissez le code d’un autre parent. Ce parent devra valider votre accès.'
                  : 'Sur le téléphone parent, ouvrez Téléphones → Code Famille. '
                        'Scannez le QR code ou saisissez le code ici. Le parent '
                        'validera ce téléphone et choisira les profils qui pourront l’utiliser.',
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
                      ? 'Les profils et appareils locaux seront conservés. Les autres parents devront rejoindre la nouvelle famille.'
                      : 'La demande remplacera l’ancienne famille et ses profils dès son envoi. Les appareils resteront associés à ce téléphone.',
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
            if (widget.parent && widget.reconnectName == null)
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

typedef ProfileEdit = ({String name, Set<String> channels, String? verifier});

/// The PIN is discarded inside this dialog. Only its verifier reaches the roster.
class FamilyProfileEditor extends StatefulWidget {
  const FamilyProfileEditor({
    super.key,
    required this.roster,
    required this.derive,
    this.id,
    this.device,
    this.initialDevice,
  });
  final FamilyRoster roster;
  final String? id;
  final String? device;
  final String? initialDevice;
  final Future<String> Function(String) derive;
  @override
  State<FamilyProfileEditor> createState() => _FamilyProfileEditorState();
}

class _FamilyProfileEditorState extends State<FamilyProfileEditor> {
  late final r = widget.roster;
  late final name = TextEditingController(text: r.profiles[widget.id]);
  final code = TextEditingController();
  final confirmation = TextEditingController();
  late final selected = <String>{
    if (widget.id != null) ...r.channelsFor(widget.id!),
    if (widget.initialDevice != null) widget.initialDevice!,
  };
  bool saving = false;
  String? error;
  final errorLabel = GlobalKey();
  bool get existing => widget.id != null && r.hasCode(widget.id!);
  @override
  void dispose() {
    name.dispose();
    code.dispose();
    confirmation.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    try {
      final label = familyName(name.text.trim());
      if (label.length > 32) {
        throw const FamilyError('Le prénom est limité à 32 caractères.');
      }
      if (r.profiles.entries.any(
        (e) =>
            e.key != widget.id && e.value.toLowerCase() == label.toLowerCase(),
      )) {
        throw const FamilyError('Ce prénom est déjà utilisé.');
      }
      final pin = code.text;
      if ((!existing || pin.isNotEmpty) &&
          !RegExp(r'^[0-9]{4,8}$').hasMatch(pin)) {
        throw const FamilyError('Saisissez un code de 4 à 8 chiffres.');
      }
      if (pin != confirmation.text) {
        throw const FamilyError('Les deux codes sont différents.');
      }
      setState(() {
        saving = true;
        error = null;
      });
      final verifier = pin.isEmpty ? null : await widget.derive(pin);
      if (!mounted) return;
      // Validate before closing so a duplicate code never loses the other edits.
      r.edited().editProfile(widget.id, label, selected, verifier: verifier);
      Navigator.pop(context, (
        name: label,
        channels: selected,
        verifier: verifier,
      ));
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e is FamilyError
              ? e.message
              : 'Impossible de préparer le code. Vérifiez la session parent.';
          saving = false;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final label = errorLabel.currentContext;
          if (label != null) Scrollable.ensureVisible(label);
        });
      }
    }
  }

  Widget pinField(TextEditingController field, String label) => TextField(
    enabled: !saving,
    controller: field,
    obscureText: true,
    enableSuggestions: false,
    autocorrect: false,
    enableIMEPersonalizedLearning: false,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(8),
    ],
    decoration: InputDecoration(
      labelText: label,
      prefixIcon: const Icon(Icons.pin_outlined),
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.all(16),
    title: Text(widget.id == null ? 'Créer un profil' : 'Modifier le profil'),
    content: SizedBox(
      width: 430,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            enabled: !saving,
            controller: name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Prénom de l’enfant'),
          ),
          space,
          Text(
            existing
                ? 'Laissez les deux champs vides pour conserver le code sur tous les appareils.'
                : 'Un seul code de 4 à 8 chiffres pour tous les Android gérés de cet enfant.',
          ),
          const SizedBox(height: 8),
          pinField(code, existing ? 'Nouveau code' : 'Code enfant'),
          space,
          pinField(confirmation, 'Confirmer le code'),
          const SectionTitle('Appareils du profil'),
          if (widget.device case final String device)
            Text(device)
          else if (r.devices.isEmpty)
            const Text('Vous pourrez ajouter ses appareils plus tard.')
          else ...[
            const Text(
              'Cochez tous les appareils utilisés par cet enfant. Un appareil peut être partagé.',
            ),
            for (final e in r.names.entries)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(e.value),
                value: selected.contains(e.key),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (r.profilesFor(e.key).any((id) => id != widget.id))
                      Text(
                        'Aussi utilisé par ${r.profilesFor(e.key).where((id) => id != widget.id).map((id) => r.profiles[id]).join(', ')}',
                      ),
                    if (r.platforms[e.key] == 'ios')
                      const Text(
                        'iPhone · Sans verrouillage ni installation automatique',
                      ),
                  ],
                ),
                onChanged: saving
                    ? null
                    : (v) => setState(() {
                        if (v == true) {
                          selected.add(e.key);
                        } else {
                          selected.remove(e.key);
                        }
                      }),
              ),
          ],
          space,
          if (widget.id == null)
            const Text(
              '30 minutes par jour par défaut. Choisissez ensuite les applications du profil.',
            ),
          const Text(
            'Sur Android géré, les profils familiaux remplacent temporairement les profils locaux. Le dernier retrait rétablit le mode local.',
          ),
          if (error != null)
            Text(
              error!,
              key: errorLabel,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: saving ? null : save,
        child: Text(
          saving
              ? 'Enregistrement…'
              : widget.id == null
              ? 'Créer'
              : 'Enregistrer',
        ),
      ),
    ],
  );
}

class DeviceProfilesDialog extends StatefulWidget {
  const DeviceProfilesDialog({
    super.key,
    required this.roster,
    required this.name,
    this.channel,
    this.number,
  });
  final FamilyRoster roster;
  final String name;
  final String? channel, number;
  @override
  State<DeviceProfilesDialog> createState() => _DeviceProfilesDialogState();
}

class _DeviceProfilesDialogState extends State<DeviceProfilesDialog> {
  late final selected = <String>{
    if (widget.channel != null) ...widget.roster.profilesFor(widget.channel!),
  };
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('Qui utilise « ${widget.name} » ?'),
    content: SizedBox(
      width: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.number != null)
            Text('Vérifiez le numéro ${widget.number} sur cet appareil.'),
          const Text(
            'Choisissez un ou plusieurs profils. Le code et les applications suivront chaque enfant.',
          ),
          for (final entry in widget.roster.profiles.entries)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(entry.value),
              value: selected.contains(entry.key),
              subtitle: widget.roster.hasCode(entry.key)
                  ? null
                  : const Text(
                      'Ancien profil · Définir un code dans l’onglet Enfants avant le partage.',
                    ),
              onChanged: (v) => setState(() {
                if (v == true) {
                  selected.add(entry.key);
                } else {
                  selected.remove(entry.key);
                }
              }),
            ),
          if (widget.channel != null && selected.isEmpty)
            const Text(
              'Sans profil familial, cet appareil reprend ses réglages locaux.',
            ),
          TextButton.icon(
            onPressed: () =>
                Navigator.pop(context, (create: true, ids: selected)),
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('Créer un enfant'),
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
        onPressed: widget.channel == null && selected.isEmpty
            ? null
            : () => Navigator.pop(context, (create: false, ids: selected)),
        child: Text(widget.channel == null ? 'Associer' : 'Enregistrer'),
      ),
    ],
  );
}
