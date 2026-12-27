part of 'main.dart';

extension _FamilyManagement on _FamilyHomeState {
  Future<void> forgetConsole() async {
    if (!admin || !familyConsole || busy || familyRefreshing) return;
    final started = epoch;
    final confirmed = await prompt(
      const Prompt(
        'Retirer cet accès parent ?',
        'Les données parentales et les associations de cet espace seront effacées sur cet appareil. '
            'Le profil enfant, la supervision et les autres parents resteront en place.',
        [],
        action: 'Retirer l’accès',
      ),
    );
    if (confirmed == null || !active(started) || !admin || familyRefreshing) {
      return;
    }
    stopSubscriptions();
    stopLiveTime();
    familySetState(() => busy = true);
    try {
      await channel.invokeMethod<void>('forgetConsole');
      screenRequests.removeWhere((key, _) => key.$1);
      if (active(started)) await lock();
    } on PlatformException catch (error) {
      if (active(started)) notify(_familyMessage(error));
    } finally {
      if (mounted) familySetState(() => busy = false);
      if (active(started)) listenForRequests();
    }
  }

  Future<void> selectConsole(bool enabled) async {
    if (!consoleAvailable || busy || familyConsole == enabled) return;
    final started = ++epoch;
    stopSubscriptions();
    stopLiveTime();
    refresh?.cancel();
    ScaffoldMessenger.of(context).clearSnackBars();
    familySetState(() {
      busy = true;
      syncing = false;
      childMembership = enabled ? family : null;
      familyConsole = enabled;
      family = null;
      familyError = null;
      familyLoaded = familyReading = familyRefreshing = false;
      apps = null;
      tab = 0;
    });
    try {
      await load();
    } finally {
      if (mounted) familySetState(() => busy = false);
      if (active(started)) listenForRequests();
    }
  }

  // Knowing a child's family code only permits a new enrollment request.
  // The other parent has to approve this distinct identity on their device.
  Future<void> requestFamilyAccess() async {
    final child = childMembership;
    if (!familyConsole ||
        !admin ||
        busy ||
        family != null ||
        child == null ||
        child.parent ||
        !child.approved) {
      return;
    }
    final started = epoch;
    final confirmed = await prompt(
      const Prompt(
        'Autoriser un nouvel espace parent ?',
        'Un parent déjà associé devra valider la demande dans Téléphones. '
            'Le mot de passe administrateur de cet appareil donnera ensuite accès à toute la famille.',
        [],
        action: 'Envoyer la demande',
      ),
    );
    if (confirmed == null || !active(started) || !admin || family != null) {
      return;
    }
    familySetState(() => busy = true);
    try {
      var api = _api(child);
      String invitation;
      final suggested = 'Parent · ${child.name}';
      var name = suggested.length <= 40 ? suggested : child.name;
      String? reconnectChildId;
      try {
        invitation = await api.verifyInvitation();
      } on FamilyError catch (error) {
        if (error.status != 404) rethrow;
        if (!mounted || !active(started)) return;
        familySetState(() => busy = false);
        late String verified;
        final input = await familySetupDialog(
          context,
          parent: true,
          reconnectName: name,
          existingChildren: 0,
          server: child.server,
          requestCamera: requestCamera,
          prepare: (input) async {
            try {
              api = FamilyApi(
                input.server,
                input.code,
                transport: widget.familyTransport,
              );
              verified = await api.verifyInvitation();
              return null;
            } catch (issue) {
              return _familyMessage(issue);
            }
          },
        );
        if (input == null || !active(started) || family != null) return;
        familySetState(() => busy = true);
        invitation = verified;
        name = input.name;
        reconnectChildId = child.id;
      }
      if (!active(started)) return;
      final account = await api.prepare(
        invitation,
        name,
        reconnectChildId: reconnectChildId,
      );
      await _saveFamily(account, started, first: true);
      if (active(started)) await refreshFamily(manual: true);
    } catch (error) {
      if (active(started)) notify(_familyMessage(error));
    } finally {
      if (mounted) familySetState(() => busy = false);
      if (active(started)) listenForRequests();
    }
  }

  bool get supportsFamily => state?['familySupported'] == true;
  FamilyRoster? get roster => family?.roster;
  bool get familyMissing =>
      parent && family?.approved == true && familyError?.status == 404;
  bool active(int started) => mounted && started == epoch;

  FamilyApi _api(FamilyAccount account) => FamilyApi(
    account.server,
    account.code,
    transport: widget.familyTransport,
  );

  void stopLiveTime() {
    timeListener?.cancel();
    timeListener = null;
    watchedRoster = null;
    liveTime = null;
    timeDisconnected = false;
  }

  // One read for all children. A roster refresh, dialog or mailbox read must
  // not restart the subscription or replace a newer live balance.
  void listenForTime() {
    final current = family;
    final r = current?.roster;
    if (!mounted ||
        !admin ||
        !parent ||
        current == null ||
        r == null ||
        !r.devices.keys.any(
          (c) =>
              r.platforms[c] == 'android' &&
              r.profilesFor(c).any(r.plans.containsKey),
        ) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      stopLiveTime();
      return;
    }
    if (watchedRoster == r) return;
    stopLiveTime();
    watchedRoster = r;
    final started = epoch;
    final api = _api(current);
    void schedule(Duration delay) {
      late final Timer timer;
      bool valid() =>
          active(started) && admin && timeListener == timer && roster == r;
      timer = Timer(delay, () async {
        if (!valid()) return;
        var retry = const Duration(milliseconds: 100);
        try {
          final next = await api.watchTime(current, liveTime?.revision);
          if (!valid()) return;
          if (next.version != r.version) {
            // Only the regular authenticated refresh can import a changed plan.
            if (next.version > r.version &&
                !busy &&
                mounted &&
                ModalRoute.isCurrentOf(context) == true) {
              await refreshFamily();
            }
            retry = const Duration(seconds: 2);
          } else if (next.revision != liveTime?.revision ||
              timeDisconnected ||
              next.clock.improves(liveTime!.clock)) {
            familySetState(() {
              liveTime = next;
              timeDisconnected = false;
            });
          }
        } catch (error) {
          if (!valid()) return;
          // Older relays still provide balances on the regular family read.
          final legacy =
              error is FamilyError &&
              (error.status == 404 || error.status == 405);
          if (!timeDisconnected || (legacy && liveTime != null)) {
            familySetState(() {
              timeDisconnected = true;
              if (legacy) liveTime = null;
            });
          }
          retry = legacy
              ? const Duration(minutes: 1)
              : const Duration(seconds: 2);
        }
        if (valid()) schedule(retry);
      });
      timeListener = timer;
    }

    schedule(Duration.zero);
  }

  String _familyMessage(Object error) => switch (error) {
    FamilyError e => e.message,
    PlatformException e => e.message ?? 'Accès à la famille impossible.',
    TimeoutException() || IOException() =>
      'Relais familial indisponible. Vérifiez la connexion puis réessayez.',
    _ => 'Impossible de vérifier les données de la famille.',
  };

  Future<List<RowData>> _familyDevices() async =>
      rows(await channel.invokeMethod<Object?>('familyDevices'));

  // A new parent may be approved after a restart. Read the actual child
  // account and pairing again, never trust the name shown in the dialog.
  Future<void> _reconnectChild(FamilyAccount account, int started) async {
    final saved = await _FamilyHomeState._device.invokeMethod<String>(
      'familyRead',
    );
    if (saved == null || saved.isEmpty || !active(started)) return;
    final local = rows(
      await _FamilyHomeState._device.invokeMethod<Object?>('familyDevices', {
        'existingOnly': true,
      }),
    );
    if (!active(started) || local.length != 1) return;
    final child = account.reconnectedChild(
      FamilyAccount.read(saved),
      local.single,
    );
    if (child == null) return;
    await _FamilyHomeState._device.invokeMethod<void>('familyWrite', {
      'json': child.save(),
      'server': child.server,
    });
    if (active(started)) childMembership = child;
  }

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
        updated != null &&
        (first || previous?.roster?.version != updated.version);
    if (changed) {
      final devices = updated.devices;
      final old = first
          ? const <String>[]
          : previous?.roster?.devices.keys ?? const <String>[];
      final removals = old.where((id) => !devices.containsKey(id)).toList();
      _checkFamilyCapacity(devices.keys, removals);
      if (devices.isNotEmpty || removals.isNotEmpty) {
        await channel.invokeMethod<void>('familyApply', {
          'devices': devices.values.toList(),
          'removeChannels': removals,
          'server': next!.server,
        });
      }
    }
    if (!active(started)) return;
    if (familyConsole && next?.reconnectChildId != null && updated != null) {
      await _reconnectChild(next!, started);
      if (!active(started)) return;
      next = next.finishReconnect();
    }
    if (first || previous?.save() != next?.save()) {
      await channel.invokeMethod<void>('familyWrite', {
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
    listenForTime();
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

  Future<void> readFamily(int started, {required bool asParent}) async {
    familyReading = true;
    try {
      final saved = await channel.invokeMethod<String>('familyRead');
      if (!active(started)) return;
      final account = saved == null || saved.isEmpty
          ? null
          : FamilyAccount.read(saved);
      if (account != null && account.parent != asParent) {
        throw const FormatException();
      }
      family = account;
      familyLoaded = true;
      familyError = null;
    } catch (error) {
      if (active(started)) {
        familyError = FamilyError(_familyMessage(error));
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
        await channel.invokeMethod<void>('familySetupComplete');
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
        final issue = error is FamilyError
            ? error
            : FamilyError(_familyMessage(error));
        familySetState(() => familyError = issue);
        if (manual) notify(issue.message);
      }
    } finally {
      if (active(started)) familySetState(() => familyRefreshing = false);
    }
  }

  Future<void> restoreFamily() async {
    final current = family;
    if (!admin ||
        busy ||
        familyRefreshing ||
        !familyMissing ||
        current == null ||
        current.roster == null) {
      return;
    }
    final started = epoch;
    final confirmed = await prompt(
      Prompt(
        'Restaurer ce code Famille ?',
        'Utilisez le téléphone parent le plus à jour. Sa copie (version ${current.roster!.version}) '
            'rétablira le même code, les parents, les profils et les appareils sur ${current.server}. '
            'Les demandes en attente devront être renvoyées.',
        const [],
        action: 'Restaurer',
      ),
    );
    if (confirmed == null ||
        !active(started) ||
        family != current ||
        busy ||
        familyRefreshing) {
      return;
    }
    // A previous 404 may have been temporary. Recheck before publishing.
    await refreshFamily();
    if (!active(started) || family != current || !familyMissing || busy) return;
    familySetState(() => familyRefreshing = true);
    try {
      await _api(current).restore(current);
    } catch (error) {
      if (error is! FamilyError || error.status != 409) {
        if (active(started)) notify(_familyMessage(error));
        return;
      }
    } finally {
      if (active(started)) familySetState(() => familyRefreshing = false);
    }
    if (active(started) && family == current) await refreshFamily(manual: true);
  }

  Future<void> setupFamily({
    Map<String, Object?>? creation,
    bool create = false,
  }) async {
    if (busy || familyRefreshing) return;
    final previous = family;
    if (previous != null && (!admin || !familyMissing || creation != null)) {
      return;
    }
    final started = epoch;
    final isParent = creation == null ? parent : creation['parent'] == true;
    final server = previous?.server ?? state?['server'];
    late FamilyApi api;
    FamilyAccount? created;
    String? pub;

    // Keep the form open until the relay accepts the creation or invitation.
    // A failed lookup must never configure the phone or trigger cleanup.
    Future<String?> prepare(FamilySetupInput input) async {
      final customCode = input.code.startsWith(familyCreationCodePrefix)
          ? input.code.substring(familyCreationCodePrefix.length)
          : null;
      final creating = input.code.isEmpty || customCode != null;
      if (creating && !isParent) return 'Code Famille obligatoire.';
      // Recheck the original relay. A temporary outage or a recovered
      // registry must not replace an approved parent's local credentials.
      if (previous != null) {
        try {
          await _api(previous).refresh(previous);
          return 'La famille est de nouveau disponible. Annulez puis actualisez la famille.';
        } catch (error) {
          if (error is! FamilyError || error.status != 404) {
            return _familyMessage(error);
          }
        }
        if (!active(started) || family != previous) {
          return 'Session verrouillée.';
        }
      }
      try {
        final code =
            customCode ??
            (input.code.isEmpty ? FamilyApi.generateCode() : input.code);
        api = FamilyApi(input.server, code, transport: widget.familyTransport);
        if (creating) {
          final existing = creation == null
              ? await _familyDevices()
              : <RowData>[];
          if (!active(started)) return 'Session verrouillée.';
          created = await api.create(
            input.name,
            existing,
            previousRoster: previous?.roster,
          );
        } else {
          pub = await api.verifyInvitation();
        }
        return null;
      } catch (error) {
        if (creating && error is FamilyError) {
          if (error.status == 404 || error.status == 405) {
            return 'Ce relais ne permet pas de créer une famille. Vérifiez son adresse et sa version.';
          }
          if (error.status == 409) {
            return customCode == null
                ? 'Ce code existe déjà. Générez un autre code.'
                : 'Ce code Famille existe déjà. Rejoignez cette famille ou choisissez un autre code.';
          }
        }
        return _familyMessage(error);
      }
    }

    final input = await familySetupDialog(
      context,
      parent: isParent,
      create: create,
      prepare: prepare,
      requestCamera: requestCamera,
      previousName: previous?.name,
      existingChildren: children.length,
      server: server is String && server.isNotEmpty
          ? server
          : defaultFamilyServer,
    );
    if (input == null || !active(started) || family != previous) return;
    familySetState(() => busy = true);
    try {
      if (creation != null) {
        await channel.invokeMethod<void>('create', creation);
        if (!active(started)) return;
        if (!isParent) armSession(const Duration(minutes: 2));
      }
      final child = isParent ? null : (await _familyDevices()).single;
      final account =
          created ?? await api.prepare(pub!, input.name, child: child);
      // Persist the identical encrypted request for idempotent retry.
      await _saveFamily(account, started, first: true);
      if (!active(started)) return;
      if (created != null) {
        familySetState(() => busy = false);
        await showFamilyCode();
      } else {
        await refreshFamily(manual: true);
      }
    } catch (error) {
      if (active(started)) notify(_familyMessage(error));
    } finally {
      if (active(started)) await load();
      if (mounted) {
        familySetState(() => busy = false);
        listenForRequests();
      }
    }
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
    Set<String>? profiles,
    String? newGroup,
    String? newVerifier,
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
        profiles: profiles,
        newGroup: newGroup,
        newVerifier: newVerifier,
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
    final missing = familyMissing;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(missing ? 'Ancien code Famille' : 'Code Famille'),
        insetPadding: const EdgeInsets.all(16),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (missing) ...[
              const Text(
                'Le relais ne reconnaît plus ce code. Actualisez la famille. Si elle reste introuvable, choisissez « Restaurer le code Famille » dans Téléphones sur le parent le plus à jour.',
                style: TextStyle(color: amber),
              ),
              space,
            ] else
              PairingQrCode(account.displayCode, label: 'QR code Famille'),
            SelectableText(
              account.displayCode,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 19,
                fontWeight: FontWeight.bold,
                color: forest,
              ),
            ),
            const SizedBox(height: 8),
            Text(account.server, textAlign: TextAlign.center),
            space,
            if (!missing)
              const Text(
                'Sur l’autre téléphone, touchez « Scanner le QR code » ou saisissez ce code. Vérifiez le numéro de la demande avant de la valider ici.',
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

  List<RowData> devicesFor(String id) => [
    for (final device in children)
      if (roster?.profilesFor(device['channel'] as String).contains(id) ==
              true &&
          device['platform'] != 'ios' &&
          device['managedPlay'] != true)
        device,
  ];

  List<Widget> childCards(FamilyRoster r) => [
    if (r.profiles.isEmpty) ...[
      const Text(
        'Créez un enfant, puis associez ses appareils et choisissez ses applications.',
      ),
      space,
    ],
    for (final profile in r.profiles.entries)
      FamilyChildCard(
        name: profile.value,
        hasCode: r.hasCode(profile.key),
        devices: [
          for (final entry in r.names.entries)
            if (r.profilesFor(entry.key).contains(profile.key)) entry.value,
        ],
        plan: r.plans[profile.key],
        balance: liveTime?.budgets[profile.key] ?? family?.budgets[profile.key],
        clock: liveTime?.budgets[profile.key] != null
            ? liveTime!.clock
            : family?.clock,
        disconnected: timeDisconnected,
        appCount: r.allowed[profile.key]?.length,
        onEdit: () => editProfile(profile.key),
        onRemove: () => deleteProfile(profile.key),
        onPlan: () => editChildPlan(profile.key),
        onPunishment:
            r.plans.containsKey(profile.key) &&
                r
                    .channelsFor(profile.key)
                    .any((c) => r.platforms[c] == 'android')
            ? () => managePunishment(profile.key)
            : null,
        onResetTime: r.plans.containsKey(profile.key)
            ? () => resetSharedTime(profile.key)
            : null,
        onApps: () => editChildApps(profile.key),
        onInstall: devicesFor(profile.key).isEmpty
            ? null
            : () => installFor(devicesFor(profile.key), profile.key),
      ),
    OutlinedButton.icon(
      onPressed: () => editProfile(),
      icon: const Icon(Icons.person_add_alt_1_rounded),
      label: const Text('Créer un enfant'),
    ),
    space,
  ];

  Future<void> managePunishment(String id) async {
    final account = family;
    if (account == null || !admin || !parent || busy) return;
    final started = epoch;
    final name = account.roster!.profiles[id]!;
    final balance = liveTime?.budgets[id] ?? account.budgets[id];
    final current = balance?['punishment'] as FamilyJson?;
    final sessionId = current?['id'] as String?;
    int? minutes;
    if (sessionId == null) {
      minutes = await showDialog<int>(
        context: context,
        builder: (_) => PunishmentDialog(name: name),
      );
      if (minutes == null) return;
    } else {
      final confirmed = await prompt(
        Prompt(
          'Arrêter la punition de $name ?',
          'Le temps d’écran habituel et les autres restrictions resteront en vigueur sur ses appareils.',
          const [],
          action: 'Arrêter la punition',
        ),
      );
      if (confirmed == null) return;
    }
    if (!active(started) || !admin || busy) return;
    if (family?.id != account.id ||
        roster?.version != account.roster!.version) {
      notify('Le profil a changé. Vérifiez la fiche de l’enfant.');
      return;
    }
    familySetState(() => busy = true);
    try {
      await _api(account)
          .setPunishment(account, id, minutes: minutes, stopSession: sessionId);
      if (!active(started)) return;
      notify(
        sessionId == null
            ? 'Punition lancée pour $name.'
            : 'Punition de $name arrêtée.',
      );
    } catch (error) {
      if (!active(started)) return;
      notify(_familyMessage(error));
      if (error is FamilyError && error.status == 409) await refreshFamily();
    } finally {
      if (active(started)) {
        familySetState(() {
          busy = false;
          stopLiveTime();
        });
        listenForTime();
        listenForRequests();
      }
    }
  }

  Future<void> resetSharedTime(String id) async {
    final account = family;
    final live = liveTime;
    final balance = live?.budgets[id] ?? account?.budgets[id];
    if (account == null || !admin || !parent || busy || balance == null) return;
    final started = epoch;
    final name = account.roster!.profiles[id]!;
    final limit = durationLabel(balance['minutes'] as int);
    final confirmed = await prompt(
      Prompt(
        'Réinitialiser le compteur de $name ?',
        'Le temps utilisé aujourd’hui sera remis à zéro. '
            'Le planning prévoit $limit à partager entre les appareils de $name '
            'jusqu’à minuit (heure de Paris). Les bonus restants, les limites '
            'des profils et les blocages sont conservés.',
        const [],
        action: 'Réinitialiser',
      ),
    );
    if (confirmed == null || !active(started) || !admin || busy) return;
    if (family != account || familyRefreshing) {
      notify('Le solde a été actualisé. Vérifiez-le puis réessayez.');
      return;
    }
    familySetState(() => busy = true);
    try {
      final next = await _api(account).resetTime(account, id, live: live);
      if (!active(started) || family != account) return;
      familySetState(() {
        stopLiveTime();
        family = next;
      });
      notify('Compteur de $name réinitialisé.');
    } catch (error) {
      if (!active(started)) return;
      notify(_familyMessage(error));
      if (error is FamilyError && error.status == 409) await refreshFamily();
    } finally {
      if (mounted) {
        familySetState(() => busy = false);
        listenForRequests();
      }
    }
  }

  Future<void> editChildPlan(String id) async {
    final account = family!;
    final r = account.roster!;
    final first = devicesFor(id).firstOrNull;
    final result = await showDialog<ChildPlan>(
      context: context,
      builder: (_) => PlanEditor(
        name: r.profiles[id]!,
        plan:
            r.plans[id] ??
            ChildPlan.standard(
              first == null
                  ? 30
                  : _childSettings(first)?.time['minutes'] as int? ?? 30,
            ),
      ),
    );
    if (result != null) {
      await editFamily(account, (next) => next.plans[id] = result);
    }
  }

  Future<void> editChildApps(String id) async {
    final account = family!;
    final r = account.roster!;
    final result = await showDialog<({Set<String>? allowed})>(
      context: context,
      builder: (_) => ChildAppsEditor(
        name: r.profiles[id]!,
        allowed: r.allowed[id],
        devices: devicesFor(id),
      ),
    );
    if (result != null) {
      await editFamily(account, (next) {
        if (result.allowed == null) {
          next.allowed.remove(id);
        } else {
          next.allowed[id] = Set.unmodifiable(result.allowed!);
        }
      });
    }
  }

  Future<void> installFor(List<RowData> targets, String? profile) async {
    if (!online) return notify('Configurez le relais familial.');
    final started = epoch;
    final account = family;
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => InstallDialog(
        devices: targets,
        allowed: profile == null && targets.length == 1
            ? roster?.appsFor(targets.single['channel'] as String)
            : roster?.allowed[profile],
        apps: [
          if (profile != null)
            for (final device in devicesFor(profile)) ...rows(device['apps']),
        ],
      ),
    );
    if (result == null || !active(started) || !admin || !parent) return;
    if (account?.roster?.version != roster?.version) {
      return notify('Les appareils ont changé. Vérifiez la sélection.');
    }
    final recipients = result.remove('channels') as List<String>?;
    if (recipients == null) {
      await execute('installChildApp', result);
      return;
    }
    if (busy || profile == null || account == null) return;
    final failed = <String>[];
    familySetState(() => busy = true);
    try {
      await refreshFamily();
      if (!active(started) || !admin || !parent) return;
      if (familyError != null ||
          familyRefreshing ||
          roster?.version != account.roster?.version) {
        return notify('Les appareils ont changé. Vérifiez la sélection.');
      }
      for (final channel in recipients) {
        if (!active(started) ||
            !admin ||
            !parent ||
            roster?.version != account.roster?.version) {
          return;
        }
        if (!devicesFor(profile).any((d) => d['channel'] == channel)) continue;
        try {
          await this.channel.invokeMethod<void>('installChildApp', {
            ...result,
            'channel': channel,
          });
        } on PlatformException {
          failed.add(account.roster!.names[channel]!);
        }
      }
      if (!active(started) || !admin) return;
      notify(
        failed.isEmpty
            ? 'Installation demandée sur ${recipients.length} appareil(s). Vérifiez après synchronisation.'
            : 'Envoi impossible sur ${failed.join(', ')}. Vérifiez les autres appareils après synchronisation.',
      );
    } finally {
      if (mounted) {
        familySetState(() => busy = false);
        listenForRequests();
      }
    }
  }

  Future<ProfileEdit?> profileForm(
    FamilyRoster r, {
    String? id,
    String? initialDevice,
    String? device,
  }) => showDialog<ProfileEdit>(
    context: context,
    builder: (_) => FamilyProfileEditor(
      roster: r,
      id: id,
      initialDevice: initialDevice,
      device: device,
      derive: (pin) async => (await channel.invokeMethod<String>(
        'familyVerifier',
        {'pin': pin, 'salt': r.profileSalt},
      ))!,
    ),
  );

  Future<void> editProfile([String? id]) async {
    final current = family!;
    final result = await profileForm(current.roster!, id: id);
    if (result == null) return;
    await editFamily(
      current,
      (r) => r.editProfile(
        id,
        result.name,
        result.channels,
        verifier: result.verifier,
      ),
    );
  }

  Future<void> assignProfiles(String channel) async {
    final current = family!;
    final r = current.roster!;
    final choice = await showDialog<({bool create, Set<String> ids})>(
      context: context,
      builder: (_) => DeviceProfilesDialog(
        roster: r,
        name: r.names[channel]!,
        channel: channel,
      ),
    );
    if (choice == null || !mounted || !admin || current != family) return;
    if (choice.create) {
      final result = await profileForm(r, initialDevice: channel);
      if (result == null) return;
      await editFamily(current, (next) {
        next.assign(channel, choice.ids);
        next.editProfile(
          null,
          result.name,
          result.channels,
          verifier: result.verifier,
        );
      });
    } else {
      await editFamily(current, (next) => next.assign(channel, choice.ids));
    }
  }

  Future<void> deleteProfile(String profile) async {
    final current = family!;
    final ok = await prompt(
      Prompt(
        'Supprimer cet enfant ?',
        'Les appareils de ${current.roster!.profiles[profile]} resteront associés à la famille. Le planning commun et la sélection d’applications seront retirés.',
        const [],
        action: 'Supprimer',
      ),
    );
    if (ok != null) await editFamily(current, (r) => r.removeProfile(profile));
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
    Set<String>? profiles;
    ProfileEdit? created;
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
      final r = current.roster!;
      final choice = await showDialog<({bool create, Set<String> ids})>(
        context: context,
        builder: (_) => DeviceProfilesDialog(
          roster: r,
          name: join.name,
          number: join.verifier,
        ),
      );
      if (choice == null || !mounted || !admin || current != family) return;
      profiles = choice.ids;
      if (choice.create) {
        created = await profileForm(r, device: join.name);
        if (created == null) return;
      }
    }
    await editFamily(
      current,
      (_) {},
      join: join,
      approve: approve,
      profiles: profiles,
      newGroup: created?.name,
      newVerifier: created?.verifier,
    );
  }

  List<Widget> get familySetupOptions => [
    if (familyConsole && family == null && childMembership?.approved == true)
      option(
        'Accéder à la famille de cet appareil',
        Icons.family_restroom_rounded,
        requestFamilyAccess,
        'Demander la validation sur le téléphone parent déjà associé.',
      ),
    if (parent)
      option(
        'Créer un code Famille',
        Icons.add_circle_outline,
        () => setupFamily(create: true),
        'Générez un QR code à partager avec les autres appareils.',
      ),
    option(
      'Rejoindre une famille',
      Icons.qr_code_scanner,
      setupFamily,
      'Scannez ou saisissez le code d’un téléphone parent.',
    ),
  ];

  List<Widget> get familyPanels {
    if (!supportsFamily || !admin) return [];
    final account = family;
    final r = roster;
    // Keep an intermittent relay error inside the existing code tile. Inserting
    // a banner above it moves every action whenever connectivity changes.
    final inlineError = parent && account?.approved == true && !familyMissing
        ? familyError?.message
        : null;
    return [
      const SectionTitle('Ma famille'),
      if (familyError != null && inlineError == null)
        Panel(
          child: ListTile(
            leading: const Icon(Icons.cloud_off_outlined),
            title: Text(familyError!.message),
            trailing: IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Réessayer',
              onPressed: () =>
                  account == null ? load() : refreshFamily(manual: true),
            ),
          ),
        ),
      if (!familyLoaded && familyError == null) const LinearProgressIndicator(),
      if (familyMissing && r != null)
        option(
          'Restaurer le code Famille',
          Icons.restore,
          restoreFamily,
          'Conserver ce code et les associations enregistrées sur ce téléphone.',
        ),
      if (familyLoaded && (account == null || familyMissing))
        ...familySetupOptions,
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
            leading: Icon(
              familyMissing ? Icons.history : Icons.qr_code_rounded,
              color: forest,
            ),
            title: Text(familyMissing ? 'Ancien code Famille' : 'Code Famille'),
            subtitle: IndexedStack(
              index: inlineError == null ? 0 : 1,
              alignment: AlignmentDirectional.centerStart,
              children: [
                Text(
                  r == null
                      ? 'Chargement des appareils…'
                      : 'Parents · ${r.parents.values.join(' · ')}',
                ),
                if (inlineError != null)
                  Tooltip(
                    message: inlineError,
                    child: Text(
                      inlineError,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
            onTap: showFamilyCode,
            trailing: IconButton(
              icon: Icon(
                inlineError == null ? Icons.sync : Icons.cloud_off_outlined,
              ),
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
                                : 'Choisir les profils',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (r != null) ...[
          const SectionTitle('Profils enfants'),
          ...childCards(r),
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
