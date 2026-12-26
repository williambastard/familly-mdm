part of 'main.dart';

extension _FamilyManagement on _FamilyHomeState {
  bool get supportsFamily => state?['familySupported'] == true;
  FamilyRoster? get roster => family?.roster;
  bool active(int started) => mounted && started == epoch;

  FamilyApi _api(FamilyAccount account) => FamilyApi(
    account.server,
    account.code,
    transport: widget.familyTransport,
  );

  String _familyMessage(Object error) => switch (error) {
    FamilyError e => e.message,
    PlatformException e => e.message ?? 'Accès à la famille impossible.',
    TimeoutException() || IOException() =>
      'Relais familial indisponible. Vérifiez la connexion puis réessayez.',
    _ => 'Impossible de vérifier les données de la famille.',
  };

  Future<List<RowData>> _familyDevices() async => rows(
    await _FamilyHomeState.channel.invokeMethod<Object?>('familyDevices'),
  );

  // Only the active unlocked session may import devices or persist new keys.
  Future<void> _saveFamily(
    FamilyAccount? next,
    int started, {
    bool first = false,
  }) async {
    if (!active(started)) return;
    final previous = family;
    final updated = next?.roster;
    final changed =
        updated != null && previous?.roster?.version != updated.version;
    if (changed) {
      final devices = updated.devices;
      final old = previous?.roster?.devices.keys ?? const <String>[];
      final removals = old.where((id) => !devices.containsKey(id)).toList();
      _checkFamilyCapacity(devices.keys, removals);
      if (devices.isNotEmpty || removals.isNotEmpty) {
        await _FamilyHomeState.channel.invokeMethod<void>('familyApply', {
          'devices': devices.values.toList(),
          'removeChannels': removals,
          'server': next!.server,
        });
      }
    }
    if (!active(started)) return;
    if (first || previous?.save() != next?.save()) {
      await _FamilyHomeState.channel.invokeMethod<void>('familyWrite', {
        'json': next?.save() ?? '',
        if (next != null) 'server': next.server,
      });
    }
    if (!active(started)) return;
    familySetState(() {
      family = next;
      familyLoaded = true;
      familyError = null;
    });
    if (changed || first) await load();
  }

  void _checkFamilyCapacity(
    Iterable<String> devices,
    Iterable<String> removals,
  ) {
    final local = children.map((d) => d['channel']).whereType<String>().toSet()
      ..removeAll(removals);
    if ((local..addAll(devices)).length > 10) {
      throw const FamilyError(
        'Limite de dix appareils atteinte. Retirez une association locale avant d’actualiser la famille.',
      );
    }
  }

  Future<void> readFamily(int started) async {
    if (!supportsFamily || !admin || familyLoaded || familyReading) return;
    familyReading = true;
    try {
      final saved = await _FamilyHomeState.channel.invokeMethod<String>(
        'familyRead',
      );
      if (!active(started) || !admin) return;
      final account = saved == null || saved.isEmpty
          ? null
          : FamilyAccount.read(saved);
      if (account != null && account.parent != parent) {
        throw const FormatException();
      }
      familySetState(() {
        family = account;
        familyLoaded = true;
        familyError = null;
      });
      if (account != null) unawaited(refreshFamily());
    } catch (error) {
      if (active(started)) {
        familySetState(() => familyError = _familyMessage(error));
      }
    } finally {
      if (active(started)) familyReading = false;
    }
  }

  Future<void> refreshFamily({bool manual = false}) async {
    final current = family;
    if (!admin ||
        familyRefreshing ||
        current == null ||
        current.denied ||
        current.approved && !current.parent && !setupPending) {
      return;
    }
    final started = epoch;
    familySetState(() => familyRefreshing = true);
    try {
      final api = _api(current);
      var next = await api.refresh(current);
      if (!active(started) || !identical(family, current)) return;
      await _saveFamily(next, started);
      if (active(started) &&
          setupPending &&
          next.submitted &&
          !next.denied &&
          !next.parent) {
        await _FamilyHomeState.channel.invokeMethod<void>(
          'familySetupComplete',
        );
        if (active(started)) await load();
      }
      // Persist the grant before fetching the shared list. A network failure
      // must not lose a parent's key after the enrollment reply expires.
      if (next.parent &&
          next.approved &&
          next.roster == null &&
          active(started)) {
        final granted = next;
        next = await api.refresh(granted);
        if (!active(started) || !identical(family, granted)) return;
        await _saveFamily(next, started);
      }
    } catch (error) {
      if (active(started)) {
        final message = _familyMessage(error);
        familySetState(() => familyError = message);
        if (manual) notify(message);
      }
    } finally {
      if (active(started)) familySetState(() => familyRefreshing = false);
    }
  }

  Future<void> setupFamily({Map<String, Object?>? creation}) async {
    if (busy || familyRefreshing || family != null) return;
    final started = epoch;
    var offerPlay = false;
    final isParent = creation == null ? parent : creation['parent'] == true;
    final server = state?['server'];
    final input = await familySetupDialog(
      context,
      parent: isParent,
      existingChildren: children.length,
      server: server is String && server.isNotEmpty
          ? server
          : defaultFamilyServer,
    );
    if (input == null || !active(started)) return;
    familySetState(() => busy = true);
    try {
      final creating = input.code.isEmpty;
      if (creating && !isParent) {
        throw const FamilyError('Code Famille obligatoire.');
      }
      final api = FamilyApi(
        input.server,
        creating ? FamilyApi.generateCode() : input.code,
        transport: widget.familyTransport,
      );
      final existing = creation == null && creating
          ? await _familyDevices()
          : <RowData>[];
      if (!active(started)) return;
      final created = creating ? await api.create(input.name, existing) : null;
      final pub = creating ? null : await api.verifyInvitation();
      if (!active(started)) return;
      if (creation != null) {
        await _FamilyHomeState.channel.invokeMethod<void>('create', creation);
        if (!active(started)) return;
        session?.cancel();
        session = Timer(const Duration(minutes: 2), lock);
      }
      final child = isParent ? null : (await _familyDevices()).single;
      final account =
          created ?? await api.prepare(pub!, input.name, child: child);
      // Persist the identical encrypted request for idempotent retry.
      await _saveFamily(account, started, first: true);
      if (!active(started)) return;
      if (creating) {
        familySetState(() => busy = false);
        await showFamilyCode();
      } else {
        await refreshFamily(manual: true);
      }
      offerPlay =
          creation != null &&
          !isParent &&
          active(started) &&
          owner &&
          !setupPending &&
          familyError == null;
    } catch (error) {
      if (active(started)) notify(_familyMessage(error));
    } finally {
      if (active(started)) await load();
      if (mounted) {
        familySetState(() => busy = false);
        listenForRequests();
      }
    }
    if (offerPlay && active(started) && admin) await configurePlayClicks(true);
  }

  Future<void> abandonApplication() async {
    final current = family;
    if (current == null || current.approved || familyRefreshing) return;
    if (!parent) {
      await remove('local');
      return;
    }
    final started = epoch;
    final confirm = await prompt(
      const Prompt(
        'Annuler sur ce téléphone ?',
        'Vous pourrez recommencer avec un autre code. La demande peut rester visible sept jours sur le téléphone parent. Refusez-la si elle apparaît.',
        [],
        action: 'Annuler la demande',
      ),
    );
    if (confirm == null ||
        !active(started) ||
        family != current ||
        familyRefreshing) {
      return;
    }
    familySetState(() => busy = true);
    try {
      await _saveFamily(null, started, first: true);
    } catch (error) {
      if (active(started)) notify(_familyMessage(error));
    } finally {
      if (mounted) familySetState(() => busy = false);
    }
  }

  Future<void> editFamily(
    FamilyAccount current,
    void Function(FamilyRoster) change, {
    FamilyJoin? join,
    bool approve = false,
    String? group,
    String? newGroup,
  }) async {
    if (!mounted || !admin || busy || familyRefreshing) return;
    if (family != current) {
      notify('La famille a changé. Vérifiez les appareils et réessayez.');
      return;
    }
    final started = epoch;
    familySetState(() => busy = true);
    try {
      if (approve && join?.device != null) {
        _checkFamilyCapacity([
          ...current.roster!.devices.keys,
          join!.device!['channel']!,
        ], const []);
      }
      final next = await _api(current).edit(
        current,
        change,
        join: join,
        approve: approve,
        group: group,
        newGroup: newGroup,
      );
      await _saveFamily(next, started);
      if (active(started)) {
        notify(
          join == null
              ? 'Famille mise à jour.'
              : approve
              ? 'Appareil associé.'
              : 'Demande refusée.',
        );
      }
    } catch (error) {
      if (active(started)) {
        notify(_familyMessage(error));
        if (error is FamilyError && error.status == 409) await refreshFamily();
      }
    } finally {
      if (mounted) {
        familySetState(() => busy = false);
        listenForRequests();
      }
    }
  }

  Future<void> showFamilyCode() async {
    final account = family;
    if (!admin || !parent || account == null || !account.approved) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Code Famille'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Saisissez ce code sur chaque téléphone parent ou enfant, puis validez son arrivée depuis un téléphone parent déjà associé.',
            ),
            space,
            SelectableText(
              account.displayCode,
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
            space,
            Text(account.server),
            const Text(
              'Gardez ce code dans la famille. Chaque téléphone conserve son propre mot de passe administrateur.',
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy),
            label: const Text('Copier'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: account.displayCode));
              if (dialog.mounted) Navigator.pop(dialog);
            },
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Fermer'),
          ),
        ],
      ),
    );
  }

  Future<void> editGroup([String? group]) async {
    final current = family!;
    final r = current.roster!;
    final result = await familyGroupDialog(
      context,
      groupId: group,
      groups: r.groups,
      names: r.names,
      groupByChannel: r.assignments,
    );
    if (result != null) {
      await editFamily(
        current,
        (r) => r.editGroup(group, result.name, result.channels),
      );
    }
  }

  Future<void> deleteGroup(String group) async {
    final current = family!;
    final ok = await prompt(
      Prompt(
        'Supprimer ce groupe ?',
        'Les appareils de ${current.roster!.groups[group]} resteront associés à la famille. Les parents traiteront leurs demandes séparément.',
        const [],
        action: 'Supprimer',
      ),
    );
    if (ok != null) await editFamily(current, (r) => r.removeGroup(group));
  }

  Future<void> shareLocalDevices() async {
    final current = family!;
    final ok = await prompt(
      Prompt(
        'Ajouter les appareils locaux ?',
        'Les autres parents validés pourront gérer les téléphones déjà associés à cet appareil. Vous pourrez ensuite les affecter à un enfant.',
        const [],
        action: 'Partager',
      ),
    );
    if (ok == null || !mounted || current != family) return;
    try {
      final devices = await _familyDevices();
      await editFamily(current, (r) {
        for (final d in devices) {
          if (!r.devices.containsKey(d['channel'])) r.addDevice(d);
        }
      });
    } catch (error) {
      if (mounted && admin) notify(_familyMessage(error));
    }
  }

  Future<void> reviewFamilyJoin(FamilyJoin join, bool approve) async {
    final current = family!;
    String? group;
    String? newGroup;
    if (!approve || join.parent) {
      final ok = await prompt(
        Prompt(
          approve ? 'Autoriser ce parent ?' : 'Refuser cet appareil ?',
          approve
              ? 'Comparez le numéro ${join.verifier} affiché sur « ${join.name} ». Ce parent pourra gérer tous les appareils enfants et autoriser d’autres parents.'
              : '« ${join.name} » ne recevra aucun accès à la famille.',
          const [],
          action: approve ? 'Valider le parent' : 'Refuser',
        ),
      );
      if (ok == null) return;
    } else {
      final groups = current.roster!.groups;
      group = await showDialog<String>(
        context: context,
        builder: (dialog) => SimpleDialog(
          title: Text('À qui appartient « ${join.name} » ?'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                'Vérifiez le numéro ${join.verifier} sur l’appareil enfant.',
              ),
            ),
            for (final g in groups.entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, g.key),
                child: Text(g.value),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, ''),
              child: const Text(
                'Créer un groupe enfant',
                style: TextStyle(color: forest, fontWeight: FontWeight.bold),
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Annuler'),
            ),
          ],
        ),
      );
      if (group == null || !mounted || !admin) return;
      if (group.isEmpty) {
        final name = await prompt(
          const Prompt(
            'Créer un groupe enfant',
            'Les demandes identiques des appareils de cet enfant seront regroupées.',
            ['Prénom'],
            action: 'Associer',
          ),
        );
        if (name == null) return;
        newGroup = name.first;
      }
    }
    await editFamily(
      current,
      (_) {},
      join: join,
      approve: approve,
      group: group,
      newGroup: newGroup,
    );
  }

  List<Widget> get familyPanels {
    if (!supportsFamily || !admin) return [];
    final account = family;
    final r = roster;
    return [
      const SectionTitle('Ma famille'),
      if (familyError != null)
        Panel(
          child: ListTile(
            leading: const Icon(Icons.cloud_off_outlined),
            title: Text(familyError!),
            trailing: IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Réessayer',
              onPressed: () =>
                  account == null ? load() : refreshFamily(manual: true),
            ),
          ),
        ),
      if (!familyLoaded && familyError == null) const LinearProgressIndicator(),
      if (familyLoaded && account == null)
        option(
          parent ? 'Créer ou rejoindre une famille' : 'Rejoindre une famille',
          Icons.family_restroom_rounded,
          setupFamily,
          'Utilisez le même code Famille sur tous vos appareils.',
        ),
      if (account != null && account.waiting) ...[
        BannerPanel(
          account.submitted ? 'Validation en attente' : 'Envoi en attente',
          account.submitted
              ? '${account.name} · ${account.verifier}\nSur un téléphone parent déjà associé, ouvrez Téléphones et comparez ce numéro avant de valider.'
              : 'La demande est enregistrée sur ce téléphone. Vérifiez la connexion pour la transmettre à la famille.',
          icon: Icons.hourglass_top,
        ),
        TextButton.icon(
          onPressed: familyRefreshing
              ? null
              : () => refreshFamily(manual: true),
          icon: const Icon(Icons.refresh),
          label: Text(
            account.submitted ? 'Vérifier la validation' : 'Réessayer l’envoi',
          ),
        ),
      ],
      if (account?.denied == true)
        const BannerPanel(
          'Demande refusée ou expirée',
          'Annulez cette association avant de recommencer.',
          warning: true,
        ),
      if (account != null && !account.approved)
        TextButton(
          onPressed: familyRefreshing ? null : abandonApplication,
          child: Text(
            parent ? 'Annuler la demande' : 'Révoquer le code de cet appareil',
          ),
        ),
      if (account != null && account.approved && !parent)
        Panel(
          child: ListTile(
            leading: const Icon(Icons.check_circle_outline),
            title: Text(account.name),
            subtitle: const Text('Appareil enfant associé à la famille.'),
          ),
        ),
      if (account != null && account.approved && parent) ...[
        Panel(
          child: ListTile(
            leading: const Icon(Icons.family_restroom_rounded, color: forest),
            title: const Text('Code Famille'),
            subtitle: Text(
              r == null
                  ? 'Chargement des appareils…'
                  : 'Parents · ${r.parents.values.join(' · ')}',
            ),
            onTap: showFamilyCode,
            trailing: IconButton(
              icon: const Icon(Icons.sync),
              tooltip: 'Actualiser la famille',
              onPressed: familyRefreshing
                  ? null
                  : () => refreshFamily(manual: true),
            ),
          ),
        ),
        for (final join in account.pending)
          Panel(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    join.valid
                        ? '${join.parent ? 'Nouveau parent' : 'Appareil enfant'} · ${join.name}'
                        : join.name,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text('Numéro de vérification · ${join.verifier}'),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 10,
                    children: [
                      TextButton(
                        onPressed: familyRefreshing
                            ? null
                            : () => reviewFamilyJoin(join, false),
                        child: const Text('Refuser'),
                      ),
                      if (join.valid)
                        FilledButton(
                          onPressed: familyRefreshing
                              ? null
                              : () => reviewFamilyJoin(join, true),
                          child: Text(
                            join.parent
                                ? 'Vérifier le parent'
                                : 'Choisir l’enfant',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (r != null) ...[
          const SectionTitle('Groupes enfants'),
          const Text(
            'Autorisez ou refusez en une fois les demandes identiques des appareils d’un même enfant.',
          ),
          space,
          for (final g in r.groups.entries)
            Panel(
              child: ListTile(
                leading: const Icon(Icons.face_outlined, color: forest),
                title: Text(g.value),
                subtitle: Text(
                  !r.assignments.containsValue(g.key)
                      ? 'Aucun appareil'
                      : r.names.entries
                            .where((e) => r.assignments[e.key] == g.key)
                            .map((e) => e.value)
                            .join(' · '),
                ),
                onTap: familyRefreshing ? null : () => editGroup(g.key),
                trailing: IconButton(
                  onPressed: familyRefreshing ? null : () => deleteGroup(g.key),
                  tooltip: 'Supprimer le groupe',
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
            ),
          OutlinedButton.icon(
            onPressed: familyRefreshing ? null : () => editGroup(),
            icon: const Icon(Icons.group_add_outlined),
            label: const Text('Créer un groupe enfant'),
          ),
          if (children.any((d) => !r.devices.containsKey(d['channel'])))
            TextButton(
              onPressed: shareLocalDevices,
              child: const Text(
                'Partager les appareils locaux avec la famille',
              ),
            ),
        ],
      ],
    ];
  }
}
