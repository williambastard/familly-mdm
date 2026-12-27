import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'family.dart';
import 'kid_art.dart';
import 'requests.dart';

final _pinPattern = RegExp(r'^[0-9]{4,8}$');

String profileStatus(FamilyRoster? family, RowData device) {
  final channel = device['channel'] as String;
  final report = (device['settings'] as RowData?)?['profiles'] as RowData?;
  if (family != null && family.devices.containsKey(channel)) {
    final names = family.childOf(channel);
    final revision = family.profileRevision(channel);
    if (revision != null) {
      return report?['revision'] == revision
          ? '$names · Synchronisation confirmée'
          : '$names · En attente de confirmation de l’appareil';
    }
    if (report?['familyManaged'] == true) {
      return 'Retrait en attente de confirmation de l’appareil';
    }
    return names ?? 'Associer un ou plusieurs enfants';
  }
  return switch (report) {
    {'error': final String error} => 'Modification refusée. $error',
    {'children': final List profiles} when profiles.isNotEmpty => rows(
      profiles,
    ).map((c) => c['name']).join(' · '),
    _ => 'Codes, temps et applications par enfant',
  };
}

class ProfileUnlock extends StatefulWidget {
  const ProfileUnlock({super.key, required this.onUnlock});
  final ValueChanged<String>? onUnlock;

  @override
  State<ProfileUnlock> createState() => _ProfileUnlockState();
}

class _ProfileUnlockState extends State<ProfileUnlock> {
  final pin = TextEditingController();

  @override
  void dispose() {
    pin.dispose();
    super.dispose();
  }

  void submit() {
    final code = pin.text;
    if (widget.onUnlock == null || !_pinPattern.hasMatch(code)) return;
    pin.clear();
    widget.onUnlock!(code);
  }

  @override
  Widget build(BuildContext context) => KidSky(
    footer: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CodeField(controller: pin, label: 'Mon code', onSubmit: submit),
        space,
        ValueListenableBuilder(
          valueListenable: pin,
          builder: (_, value, _) => FilledButton.icon(
            onPressed:
                widget.onUnlock != null && _pinPattern.hasMatch(value.text)
                ? submit
                : null,
            icon: const Icon(Icons.lock_open_rounded),
            label: const Text('Déverrouiller'),
          ),
        ),
      ],
    ),
    child: const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'À toi de jouer !',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w900,
            color: ink,
          ),
        ),
        SizedBox(height: 8),
        Text(
          'Ton temps reste en pause pendant que tu tapes ton code. Verrouille l’écran quand tu as fini.',
        ),
      ],
    ),
  );
}

class _CodeField extends StatelessWidget {
  const _CodeField({
    required this.controller,
    required this.label,
    this.onSubmit,
    this.validator,
  });
  final TextEditingController controller;
  final String label;
  final VoidCallback? onSubmit;
  final FormFieldValidator<String>? validator;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    decoration: InputDecoration(
      labelText: label,
      prefixIcon: const Icon(Icons.pin_outlined),
    ),
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(8),
    ],
    textInputAction: onSubmit == null
        ? TextInputAction.next
        : TextInputAction.done,
    onFieldSubmitted: (_) => onSubmit?.call(),
    validator: validator,
  );
}

// Only the encrypted remote edit needs a compact table of shared package names.
Map<String, Object> remoteProfiles(String revision, List<RowData> children) {
  final packages = <String>{
    for (final child in children) ...(child['allowed'] as List).cast<String>(),
  }.toList();
  return {
    'revision': revision,
    'packages': packages,
    'children': [
      for (final child in children)
        {
          ...child,
          'allowed': [
            for (final name in (child['allowed'] as List).cast<String>())
              packages.indexOf(name),
          ],
        },
    ],
  };
}

class ProfileEditor extends StatefulWidget {
  const ProfileEditor({
    super.key,
    required this.profiles,
    required this.apps,
    required this.minutes,
    this.device,
  });
  final RowData profiles;
  final List<RowData> apps;
  final int minutes;
  final String? device;

  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  bool changed = false;
  late final children = [
    for (final child in rows(widget.profiles['children']))
      <Object?, Object?>{
        ...child,
        if (widget.profiles['packages'] case final List packages)
          'allowed': [
            for (final index in (child['allowed'] as List).cast<int>())
              packages[index],
          ],
      },
  ];

  Future<void> edit([int? index]) async {
    final result = await showDialog<RowData>(
      context: context,
      builder: (_) => _ChildForm(
        child: index == null ? null : children[index],
        others: [
          for (final (i, entry) in children.indexed)
            if (index != i) entry,
        ],
        apps: widget.apps,
        minutes: widget.minutes,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      changed = true;
      if (index == null) {
        children.add(result);
      } else {
        children[index] = result;
      }
    });
  }

  Future<void> remove(int index) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Retirer ${children[index]['name']} ?'),
        content: Text(
          'Ce profil et son temps enregistré seront supprimés à l’enregistrement.'
          '${children.length == 1 ? ' Sans profil, le compteur commun reprendra sans code enfant.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Retirer'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      setState(() {
        changed = true;
        children.removeAt(index);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Profils enfants'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.device case final String name)
            Text(name, style: Theme.of(context).textTheme.titleMedium),
          const Text(
            'Chaque enfant a son code, son temps et ses applications. '
            'Le verrouillage de l’écran ferme son profil. Les données des applications restent partagées.',
          ),
          if (widget.profiles['error'] case final String error)
            Text(
              'Dernière modification refusée. $error',
              style: const TextStyle(color: amber),
            ),
          space,
          for (final (i, child) in children.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(child['name'] as String),
              subtitle: Text(
                '${child['minutes'] ?? widget.minutes} min par jour · ${(child['allowed'] as List).length} appli(s)',
              ),
              leading: const Icon(Icons.edit_outlined),
              onTap: () => edit(i),
              trailing: IconButton(
                tooltip: 'Retirer ${child['name']}',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () => remove(i),
              ),
            ),
          if (children.length < 10)
            OutlinedButton.icon(
              onPressed: () => edit(),
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Ajouter un enfant'),
            ),
          if (changed) const Text('Enregistrer fermera le profil en cours.'),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: changed ? () => Navigator.pop(context, children) : null,
        child: const Text('Enregistrer'),
      ),
    ],
  );
}

class _ChildForm extends StatefulWidget {
  const _ChildForm({
    required this.child,
    required this.others,
    required this.apps,
    required this.minutes,
  });
  final RowData? child;
  final List<RowData> others;
  final List<RowData> apps;
  final int minutes;

  @override
  State<_ChildForm> createState() => _ChildFormState();
}

class _ChildFormState extends State<_ChildForm> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(
    text: widget.child?['name'] as String?,
  );
  late final minutes = TextEditingController(
    text: widget.child?['minutes']?.toString(),
  );
  final pin = TextEditingController();
  final confirmation = TextEditingController();
  late final allowed = (widget.child?['allowed'] as List? ?? [])
      .cast<String>()
      .toSet();
  bool get needsCode => widget.child == null;

  @override
  void dispose() {
    for (final field in [name, minutes, pin, confirmation]) {
      field.dispose();
    }
    super.dispose();
  }

  void save() {
    if (!form.currentState!.validate()) return;
    final code = pin.text.isNotEmpty ? pin.text : widget.child?['pin'];
    Navigator.pop(context, <String, Object?>{
      'id': ?widget.child?['id'],
      'name': name.text.trim(),
      'minutes': ?int.tryParse(minutes.text),
      'pin': ?code,
      'allowed': allowed.toList(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(needsCode ? 'Nouvel enfant' : 'Modifier le profil'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Prénom'),
              validator: (value) {
                final label = value!.trim();
                if (label.isEmpty || label.length > 32) {
                  return 'De 1 à 32 caractères';
                }
                if (widget.others.any(
                  (c) =>
                      (c['name'] as String).toLowerCase() ==
                      label.toLowerCase(),
                )) {
                  return 'Prénom déjà utilisé';
                }
                return null;
              },
            ),
            space,
            Text(
              needsCode
                  ? 'Un code différent par enfant, de 4 à 8 chiffres.'
                  : 'Laissez les deux champs vides pour conserver le code.',
            ),
            const SizedBox(height: 8),
            _CodeField(
              controller: pin,
              label: needsCode ? 'Code enfant' : 'Nouveau code',
              validator: (value) {
                if (!needsCode && value!.isEmpty) return null;
                if (!_pinPattern.hasMatch(value!)) return 'De 4 à 8 chiffres';
                if (widget.others.any((c) => c['pin'] == value)) {
                  return 'Code déjà utilisé';
                }
                return null;
              },
            ),
            space,
            _CodeField(
              controller: confirmation,
              label: 'Confirmer le code',
              validator: (value) =>
                  value == pin.text ? null : 'Les codes sont différents',
            ),
            space,
            TextFormField(
              controller: minutes,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Durée par jour',
                suffixText: 'min',
                helperText:
                    'Par défaut, ${widget.minutes} min comme sur l’appareil.',
                helperMaxLines: 2,
              ),
              validator: (value) {
                if (value!.isEmpty) return null;
                final n = int.tryParse(value);
                return n != null && n >= 1 && n <= 1440
                    ? null
                    : 'De 1 à 1 440 minutes';
              },
            ),
            const SectionTitle('Applications autorisées'),
            const Text(
              'Cochez les applications accessibles à cet enfant. Les applications système et protégées restent communes.',
            ),
            if (widget.apps.isEmpty)
              const Text('Aucune application à sélectionner.'),
            for (final app in widget.apps)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(app['label'] as String),
                subtitle: Text(
                  app['blocked'] == true
                      ? 'Bloquée sur l’appareil'
                      : app['packageName'] as String,
                ),
                value: allowed.contains(app['packageName']),
                onChanged:
                    app['blocked'] == true &&
                        !allowed.contains(app['packageName'])
                    ? null
                    : (checked) {
                        setState(() {
                          final package = app['packageName'] as String;
                          if (checked == true) {
                            allowed.add(package);
                          } else {
                            allowed.remove(package);
                          }
                        });
                      },
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: save, child: const Text('Valider')),
    ],
  );
}
