import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'child_plan.dart';
import 'components.dart';
import 'countdown.dart';
import 'family.dart';
import 'punishment.dart';
import 'requests.dart';
import 'remote_install.dart';
import 'screen_time.dart' show screenTimeLabel, usedTimeLabel;

const _days = [
  'Lundi',
  'Mardi',
  'Mercredi',
  'Jeudi',
  'Vendredi',
  'Samedi',
  'Dimanche',
];

String durationLabel(int minutes) {
  if (minutes == 0) return '0 min';
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  return minutes % 60 == 0
      ? '$hours h'
      : '$hours h ${(minutes % 60).toString().padLeft(2, '0')}';
}

String _allowedLabel(int count) => switch (count) {
  0 => 'Aucune application autorisée',
  1 => '1 application autorisée',
  _ => '$count applications autorisées',
};

class FamilyChildCard extends StatelessWidget {
  const FamilyChildCard({
    super.key,
    required this.name,
    required this.devices,
    required this.plan,
    required this.balance,
    this.clock,
    this.disconnected = false,
    required this.appCount,
    this.hasCode = false,
    required this.onEdit,
    required this.onPlan,
    this.onResetTime,
    this.onPunishment,
    required this.onApps,
    required this.onInstall,
    required this.onRemove,
  });
  final String name;
  final List<String> devices;
  final ChildPlan? plan;
  final FamilyJson? balance;
  final FamilyClock? clock;
  final bool disconnected;
  final int? appCount;
  final bool hasCode;
  final VoidCallback onEdit, onPlan, onApps, onRemove;
  final VoidCallback? onInstall;
  final VoidCallback? onResetTime;
  final VoidCallback? onPunishment;

  @override
  Widget build(BuildContext context) {
    final live = balance;
    // The relay reports the next Paris midnight. Noon before it is on
    // the correct civil day even if a parent is in another time zone.
    final today = live == null
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(
            live['renewAt'] as int,
            isUtc: true,
          ).subtract(const Duration(hours: 12));
    final limit = live?['minutes'] as int? ?? plan?.minutes(today);
    final spent = live?['charged'] as int?;
    final punishment = live?['punishment'] as FamilyJson?;
    final holiday = plan?.onHoliday(today) ?? false;
    final accent = holiday ? forest : indigo;
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: holiday ? mint : lavender,
                  foregroundColor: accent,
                  child: Text(
                    name.characters.first.toUpperCase(),
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 22,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontSize: 21,
                          height: 1.15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        switch (devices.length) {
                          0 => 'Aucun appareil',
                          1 => devices.single,
                          _ =>
                            '${devices.take(devices.length - 1).join(', ')} et ${devices.last}',
                        },
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Gérer $name',
                  onSelected: (action) =>
                      action == 'remove' ? onRemove() : onEdit(),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'edit',
                      child: Text('Prénom, code et appareils'),
                    ),
                    PopupMenuItem(
                      value: 'remove',
                      child: Text('Supprimer l’enfant'),
                    ),
                  ],
                ),
              ],
            ),
            space,
            Material(
              color: holiday
                  ? const Color(0xffe6f9f3)
                  : const Color(0xfff0efff),
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                onTap: onPlan,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            holiday
                                ? Icons.wb_sunny_outlined
                                : Icons.calendar_month_outlined,
                            color: accent,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              limit == null
                                  ? 'Configurer le planning'
                                  : 'Planning · ${holiday ? 'Vacances' : 'École'}',
                              style: TextStyle(
                                color: accent,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Icon(Icons.chevron_right, color: accent),
                        ],
                      ),
                      if (limit != null)
                        _BalanceDisplay(
                          limit: limit,
                          balance: live,
                          accent: accent,
                          clock: clock,
                          disconnected: disconnected,
                        )
                      else
                        const Text(
                          'Les limites de chaque appareil restent actives.',
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (onResetTime != null && spent != null && spent > 0)
              TextButton.icon(
                onPressed: onResetTime,
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Réinitialiser le compteur'),
              ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.devices_rounded, color: indigo),
              title: Text(
                devices.isEmpty
                    ? 'Associer un appareil'
                    : 'Appareils (${devices.length})',
              ),
              trailing: const Icon(Icons.chevron_right),
              subtitle: Text(
                hasCode
                    ? 'Code synchronisé · Modifier le profil'
                    : 'Définir un code commun',
              ),
              onTap: onEdit,
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.apps_rounded, color: indigo),
              title: const Text('Applications'),
              subtitle: Text(
                appCount == null
                    ? 'Selon les règles de chaque appareil'
                    : _allowedLabel(appCount!),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: onApps,
            ),
            if (onPunishment != null) ...[
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.hourglass_bottom_rounded,
                  color: punishment == null ? indigo : amber,
                ),
                title: Text(
                  punishment == null ? 'Mode punition' : 'Punition en cours',
                ),
                subtitle: punishment == null
                    ? const Text('Une question par minute choisie')
                    : PunishmentStatus.parent(
                        punishment,
                        offline: disconnected,
                        clock: clock,
                      ),
                trailing: const Icon(Icons.chevron_right),
                onTap: onPunishment,
              ),
            ],
            if (onInstall != null)
              OutlinedButton.icon(
                onPressed: onInstall,
                icon: const Icon(Icons.install_mobile_rounded),
                label: const Text('Installer à distance'),
              ),
          ],
        ),
      ),
    );
  }
}

class _BalanceDisplay extends StatefulWidget {
  const _BalanceDisplay({
    required this.limit,
    required this.balance,
    required this.accent,
    required this.clock,
    required this.disconnected,
  });

  final int limit;
  final FamilyJson? balance;
  final Color accent;
  final FamilyClock? clock;
  final bool disconnected;

  @override
  State<_BalanceDisplay> createState() => _BalanceDisplayState();
}

class _BalanceDisplayState extends State<_BalanceDisplay> {
  final ticker = CountdownTicker();
  List<int> get running =>
      (widget.balance?['running'] as List?)?.cast<int>() ?? const [];

  @override
  void initState() {
    super.initState();
    restart();
  }

  @override
  void didUpdateWidget(_BalanceDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.balance != oldWidget.balance ||
        widget.clock != oldWidget.clock) {
      restart();
    }
  }

  void restart() {
    ticker.start(
      initial: widget.clock?.elapsed ?? 0,
      nextDelay: (elapsed) {
        final active = running.where((ms) => ms > elapsed);
        if (active.isEmpty) return null;
        final reserved = active.fold<int>(0, (sum, ms) => sum + ms - elapsed);
        final used = (widget.balance!['charged'] as int) - reserved;
        final count = active.length;
        final untilSecond = (1000 - used % 1000 + count - 1) ~/ count;
        final expiry = active.reduce((a, b) => a < b ? a : b) - elapsed;
        return expiry < untilSecond ? expiry : untilSecond;
      },
      redraw: () => setState(() {}),
    );
  }

  @override
  void dispose() {
    ticker.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = ticker.elapsed;
    final limit = widget.limit;
    final spent = widget.balance?['charged'] as int?;
    final active = running.where((ms) => ms > elapsed);
    final reserved = active.fold<int>(0, (total, ms) => total + ms - elapsed);
    final total = limit * 60000;
    final used = max(0, (spent ?? 0) - reserved);
    final remaining = max(0, total - used);
    final seconds = (remaining + 999) ~/ 1000;
    final live = widget.balance?['running'] != null;
    final label = live
        ? screenTimeLabel(remaining)
        : durationLabel((seconds + 59) ~/ 60);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Text(
          limit == 0
              ? '0 min de temps prévu'
              : spent == null
              ? '${durationLabel(limit)} aujourd’hui'
              : '$label sur ${durationLabel(limit)}',
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w900,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        if (spent != null && limit > 0) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: remaining / total,
            color: widget.accent,
            backgroundColor: Colors.white,
            minHeight: 8,
            borderRadius: BorderRadius.circular(6),
          ),
        ],
        const SizedBox(height: 6),
        if (spent != null)
          Text(
            live || used == 0
                ? usedTimeLabel(used)
                : 'Temps débité · ${screenTimeLabel(used)}',
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        Text(switch (active.length) {
          _ when spent == null => 'Limite commune aux Android gérés',
          _ when !live => 'Solde hors réservations · Actualisation périodique',
          _ when widget.disconnected =>
            'Dernier solde connu · En attente du relais',
          0 when remaining == 0 => 'Temps partagé écoulé',
          0 => 'Aucun appareil actif',
          1 => 'En direct · 1 appareil actif',
          final n => 'En direct · $n appareils actifs',
        }, style: const TextStyle(fontSize: 13)),
      ],
    );
  }
}

class PlanEditor extends StatefulWidget {
  const PlanEditor({super.key, required this.name, required this.plan});
  final String name;
  final ChildPlan plan;

  @override
  State<PlanEditor> createState() => _PlanEditorState();
}

class _PlanEditorState extends State<PlanEditor> {
  late final weeks = [
    for (final week in [widget.plan.school, widget.plan.holiday])
      [for (final n in week) TextEditingController(text: n.toString())],
  ];
  late String mode = widget.plan.mode;
  late DateTime? start = widget.plan.from;
  late DateTime? end = widget.plan.until;
  late int tab = widget.plan.onHoliday(DateTime.now()) ? 1 : 0;
  bool errors = false;

  @override
  void dispose() {
    for (final fields in weeks) {
      for (final controller in fields) {
        controller.dispose();
      }
    }
    super.dispose();
  }

  bool valid(TextEditingController field) {
    final value = int.tryParse(field.text);
    return value != null && value >= 0 && value <= 1440;
  }

  void save() {
    for (final (index, fields) in weeks.indexed) {
      if (!fields.every(valid)) {
        setState(() {
          tab = index;
          errors = true;
        });
        return;
      }
    }
    List<int> read(int index) =>
        weeks[index].map((e) => int.parse(e.text)).toList();
    Navigator.pop(
      context,
      ChildPlan(
        school: read(0),
        holiday: read(1),
        mode: mode,
        from: mode == 'dates' ? start : null,
        until: mode == 'dates' ? end : null,
      ),
    );
  }

  String formatDay(DateTime d) => '${d.day}/${d.month}/${d.year}';

  Future<void> pickDates() async {
    final result = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
      initialDateRange: start == null
          ? null
          : DateTimeRange(start: start!, end: end!),
      helpText: 'Jours de vacances inclus',
      saveText: 'Valider',
      cancelText: 'Annuler',
      initialEntryMode: DatePickerEntryMode.calendarOnly,
    );
    if (!mounted || result == null) return;
    setState(() {
      mode = 'dates';
      tab = 1;
      start = result.start;
      end = result.end;
    });
  }

  @override
  Widget build(BuildContext context) => _Editor(
    title: 'Planning de ${widget.name}',
    save: save,
    children: [
      const Text(
        'Une seule réserve de temps pour tous ses Android gérés. Le compteur repart à minuit, heure de Paris.',
      ),
      const SectionTitle('Planning actif'),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final choice in const [
            ('school', 'École'),
            ('holiday', 'Vacances'),
            ('dates', 'Dates'),
          ])
            ChoiceChip(
              label: Text(choice.$2),
              selected: mode == choice.$1,
              onSelected: (_) {
                if (choice.$1 == 'dates') {
                  pickDates();
                } else {
                  setState(() {
                    mode = choice.$1;
                    tab = mode == 'holiday' ? 1 : 0;
                  });
                }
              },
            ),
        ],
      ),
      if (mode == 'dates')
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Du ${formatDay(start!)} au ${formatDay(end!)} inclus'),
          subtitle: const Text('Retour automatique au planning École.'),
          trailing: const Icon(Icons.date_range_rounded),
          onTap: pickDates,
        ),
      const SectionTitle('Durées par jour'),
      const Text(
        'Modifiez les deux semaines séparément. Saisissez 0 pour ne prévoir aucune minute ce jour-là.',
      ),
      space,
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final (index, title) in [
            'Semaine d’école',
            'Semaine de vacances',
          ].indexed)
            ChoiceChip(
              label: Text(title),
              selected: tab == index,
              onSelected: (_) => setState(() => tab = index),
            ),
        ],
      ),
      space,
      Panel(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(
            children: [
              for (final (index, day) in _days.indexed) ...[
                if (index != 0) const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          day,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: index >= 5 ? forest : ink,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 120,
                        child: TextField(
                          key: ValueKey((tab, index)),
                          controller: weeks[tab][index],
                          decoration: InputDecoration(
                            suffixText: 'min',
                            isDense: true,
                            errorText: errors && !valid(weeks[tab][index])
                                ? '0 à 1 440'
                                : null,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 14,
                            ),
                          ),
                          textAlign: TextAlign.center,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(4),
                          ],
                          onChanged: (_) {
                            if (errors) setState(() {});
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              TextButton.icon(
                icon: const Icon(Icons.copy_all_rounded),
                label: const Text('Copier lundi sur les 7 jours'),
                onPressed: () => setState(() {
                  for (final field in weeks[tab].skip(1)) {
                    field.text = weeks[tab].first.text;
                  }
                }),
              ),
            ],
          ),
        ),
      ),
      space,
      const Text(
        'Le planning remplace la durée de chaque appareil et nécessite une connexion au relais. Un profil à code peut imposer une limite plus courte. Les bonus d’exercices, si vous les activez, restent propres à chaque appareil.',
      ),
    ],
  );
}

class _Editor extends StatelessWidget {
  const _Editor({
    required this.title,
    required this.save,
    required this.children,
  });
  final String title;
  final VoidCallback save;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
    child: Scaffold(
      appBar: AppBar(
        leading: const CloseButton(),
        title: Text(
          title,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: pageWidth),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: children,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: save,
                      child: const Text('Enregistrer'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class ChildAppsEditor extends StatefulWidget {
  const ChildAppsEditor({
    super.key,
    required this.name,
    required this.allowed,
    required this.devices,
  });
  final String name;
  final Set<String>? allowed;
  final List<RowData> devices;
  @override
  State<ChildAppsEditor> createState() => _ChildAppsEditorState();
}

class _ChildAppsEditorState extends State<ChildAppsEditor> {
  late final apps = <String, String>{
    for (final key in widget.allowed ?? <String>{}) key: key,
    for (final device in widget.devices)
      for (final app in rows(device['apps']))
        app['packageName'] as String: app['label'] as String,
  };
  late final selected = (widget.allowed ?? apps.keys).toSet();
  late bool restrict = widget.allowed != null;
  String search = '';
  final package = TextEditingController();
  String? error;

  @override
  void dispose() {
    package.dispose();
    super.dispose();
  }

  void addPackage() {
    final name = installPackage(package.text);
    if (name == null) {
      setState(() => error = 'Lien Google Play ou paquet invalide.');
      return;
    }
    setState(() {
      apps.putIfAbsent(name, () => name);
      selected.add(name);
      error = null;
      package.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final packages =
        apps.keys
            .where((k) => '${apps[k]} $k'.toLowerCase().contains(search))
            .toList()
          ..sort(
            (a, b) => apps[a]!.toLowerCase().compareTo(apps[b]!.toLowerCase()),
          );
    return _Editor(
      title: 'Applications de ${widget.name}',
      save: () => Navigator.pop(context, (allowed: restrict ? selected : null)),
      children: [
        const Text(
          'Les applis Play compatibles se synchronisent entre ses Android gérés. Les blocages locaux restent prioritaires.',
        ),
        space,
        Panel(
          child: SwitchListTile(
            value: restrict,
            title: const Text('Limiter à ma sélection'),
            subtitle: Text(
              restrict
                  ? _allowedLabel(selected.length)
                  : 'Toutes les applications non bloquées sont accessibles.',
            ),
            onChanged: (v) => setState(() => restrict = v),
          ),
        ),
        if (restrict) ...[
          if (selected.isEmpty)
            const Text(
              'Toutes les applications gérables seront bloquées.',
              style: TextStyle(color: amber),
            ),
          space,
          TextField(
            controller: package,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Lien Google Play ou paquet',
              helperText: 'Autoriser une application avant son installation.',
              helperMaxLines: 2,
              errorText: error,
              suffixIcon: IconButton(
                tooltip: 'Ajouter à la sélection',
                onPressed: addPackage,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ),
            onSubmitted: (_) => addPackage(),
          ),
          space,
          if (apps.isNotEmpty) ...[
            TextField(
              decoration: const InputDecoration(
                hintText: 'Rechercher une application',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => search = v.trim().toLowerCase()),
            ),
            space,
            for (final key in packages)
              CheckboxListTile(
                value: selected.contains(key),
                title: Text(apps[key]!),
                subtitle: Text(
                  [
                    for (final device in widget.devices)
                      for (final app in rows(device['apps']))
                        if (app['packageName'] == key)
                          "${device['name']}${app['blocked'] == true ? ' (bloquée)' : ''}",
                    if (key != apps[key]) key,
                  ].join(' · '),
                ),
                contentPadding: EdgeInsets.zero,
                onChanged: (value) => setState(() {
                  if (value == true) {
                    selected.add(key);
                  } else {
                    selected.remove(key);
                  }
                }),
              ),
            if (packages.isEmpty) const Text('Aucun résultat.'),
          ] else
            const Text(
              'Associez puis synchronisez un appareil pour obtenir la liste des applications.',
            ),
        ],
      ],
    );
  }
}

class DeviceApps extends StatefulWidget {
  const DeviceApps({
    super.key,
    required this.apps,
    required this.allowed,
    required this.onBlock,
    required this.onUninstall,
    this.local = false,
  });
  final List<RowData> apps;
  final Set<String>? allowed;
  final void Function(RowData app, bool blocked) onBlock;
  final ValueChanged<RowData> onUninstall;
  final bool local;

  @override
  State<DeviceApps> createState() => _DeviceAppsState();
}

class _DeviceAppsState extends State<DeviceApps> {
  String search = '';
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    if (widget.apps.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('Liste en attente. Synchronisez le téléphone de l’enfant.'),
      );
    }
    final filtered = widget.apps
        .where(
          (app) =>
              widget.apps.length <= 6 ||
              "${app['label']} ${app['packageName']}".toLowerCase().contains(
                search,
              ),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.apps.length > 6) ...[
          space,
          TextField(
            decoration: InputDecoration(
              hintText: 'Rechercher parmi ${widget.apps.length} applications',
              prefixIcon: const Icon(Icons.search_rounded),
            ),
            onChanged: (v) => setState(() {
              search = v.trim().toLowerCase();
              expanded = false;
            }),
          ),
        ],
        if (filtered.isEmpty) const Text('Aucun résultat.'),
        for (final app in filtered.take(expanded ? filtered.length : 6))
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(app['label'] as String),
            subtitle: Text(
              [
                if (widget.allowed?.contains(app['packageName']) == false)
                  'Hors sélection de l’enfant',
                if (app['system'] == true) 'Préinstallée',
                app['packageName'] as String,
              ].join(' · '),
            ),
            leading: Switch(
              value: app['blocked'] != true,
              onChanged: (value) => widget.onBlock(app, !value),
            ),
            trailing: app['system'] == true
                ? const Tooltip(
                    message: 'Application préinstallée · Blocage uniquement',
                    child: Icon(Icons.android_rounded),
                  )
                : IconButton(
                    tooltip: widget.local
                        ? 'Désinstaller de cet appareil'
                        : 'Désinstaller à distance',
                    onPressed: () => widget.onUninstall(app),
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: Colors.red,
                    ),
                  ),
          ),
        if (filtered.length > 6)
          TextButton(
            onPressed: () => setState(() => expanded = !expanded),
            child: Text(
              expanded
                  ? 'Réduire la liste'
                  : 'Afficher les ${filtered.length} applications',
            ),
          ),
      ],
    );
  }
}
