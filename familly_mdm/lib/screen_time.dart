import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'requests.dart';
import 'updates.dart';

const _grades = ['CE2', 'CM1', 'CM2', '6ᵉ', '5ᵉ', '4ᵉ'];

String _renewal(RowData time) {
  final at = time['renewAt'] as int;
  if (at == 0) return 'Le compteur démarrera à la première utilisation.';
  final date = DateTime.fromMillisecondsSinceEpoch(at);
  String two(int value) => value.toString().padLeft(2, '0');
  return 'Renouvellement le ${two(date.day)}/${two(date.month)} '
      'à ${date.hour} h ${two(date.minute)}.';
}

/// Only animates the display. Android owns the clock and decides when to lock.
class RemainingTime extends StatefulWidget {
  const RemainingTime(this.time, {super.key, required this.paused});
  final RowData time;
  final bool paused;

  @override
  State<RemainingTime> createState() => _RemainingTimeState();
}

class _RemainingTimeState extends State<RemainingTime> {
  final elapsed = Stopwatch();
  Timer? ticker;

  @override
  void initState() {
    super.initState();
    restart();
  }

  @override
  void didUpdateWidget(RemainingTime oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.time != oldWidget.time || widget.paused != oldWidget.paused) {
      restart();
    }
  }

  void restart() {
    ticker?.cancel();
    elapsed
      ..stop()
      ..reset();
    if (widget.paused || widget.time['renewAt'] == 0) return;
    elapsed.start();
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final time = widget.time;
    final ms = (time['remaining'] as int) - elapsed.elapsedMilliseconds;
    final seconds = ms > 0 ? (ms + 999) ~/ 1000 : 0;
    final bonus = (time['earned'] as int) ~/ 60000;
    if (!widget.paused) {
      final total = ((time['minutes'] as int) + bonus) * 60;
      final low = seconds <= 300;
      return Container(
        decoration: BoxDecoration(
          color: forest,
          borderRadius: BorderRadius.circular(24),
        ),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(20),
        child: DefaultTextStyle.merge(
          style: const TextStyle(
            fontSize: 14,
            color: Colors.white,
            height: 1.35,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.timer_outlined, color: mint, size: 22),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Ton temps restant',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${seconds ~/ 60} min ${(seconds % 60).toString().padLeft(2, '0')} s',
                style: const TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: total > 0 ? (seconds / total).clamp(0, 1) : 0,
                minHeight: 9,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: Colors.white24,
                color: low ? const Color(0xffffce8c) : mint,
                semanticsLabel: 'Temps restant',
              ),
              const SizedBox(height: 12),
              Text(
                '${time['minutes']} min par jour${bonus == 0 ? '' : ' + $bonus min gagnées'}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                _renewal(time),
                style: const TextStyle(color: Color(0xffddf2e6)),
              ),
            ],
          ),
        ),
      );
    }
    return Panel(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: const Icon(Icons.timer_outlined, color: forest),
        title: Text(
          seconds == 0
              ? 'Temps écoulé'
              : '${seconds ~/ 60} min ${(seconds % 60).toString().padLeft(2, '0')} s restantes',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          '${time['minutes']} min par jour${bonus == 0 ? '' : ' + $bonus min gagnées'}\n${_renewal(time)}',
        ),
      ),
    );
  }
}

class TimeOut extends StatelessWidget {
  const TimeOut(
    this.time, {
    super.key,
    required this.onAnswer,
    required this.onCall,
    required this.onEmergency,
  });
  final RowData time;
  final void Function(String, int)? onAnswer;
  final ValueChanged<String> onCall;
  final VoidCallback onEmergency;

  @override
  Widget build(BuildContext context) {
    final blocked = time['accessBlocked'] == true;
    final exercise = blocked ? null : time['exercise'] as RowData?;
    final numbers = (time['numbers'] as List).cast<String>();
    final done = time['successes'] as int;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BannerPanel(
          blocked ? 'Accès bloqué' : 'Time Out !',
          blocked
              ? 'Un parent a bloqué ce téléphone. Il peut rétablir l’accès à distance.'
              : 'Ton temps d’écran est écoulé. ${_renewal(time)}',
          icon: blocked ? Icons.lock_outline : Icons.hourglass_bottom_rounded,
        ),
        const SectionTitle('Appels'),
        if (time['filter'] == true)
          for (final number in numbers)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: FilledButton.icon(
                onPressed: () => onCall(number),
                icon: const Icon(Icons.phone_outlined),
                label: Text(number),
              ),
            )
        else if (numbers.isNotEmpty)
          const Text('Ton parent doit activer les appels autorisés.'),
        OutlinedButton.icon(
          onPressed: onEmergency,
          icon: const Icon(Icons.emergency_outlined),
          label: const Text('Appel d’urgence'),
        ),
        if (exercise != null) ...[
          const SizedBox(height: 8),
          SectionTitle('Gagne ${time['bonus']} min'),
          Panel(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('$done / 5 bonnes réponses'),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: done / 5,
                    color: forest,
                    backgroundColor: mint,
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  space,
                  Text(
                    '${exercise['subject']}  ·  ${_grades[time['level'] as int]}',
                    style: const TextStyle(
                      color: forest,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    exercise['question'] as String,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final (i, label)
                      in (exercise['choices'] as List).indexed)
                    Padding(
                      padding: const EdgeInsets.only(top: 9),
                      child: OutlinedButton(
                        key: ValueKey((exercise['id'], i)),
                        onPressed: onAnswer == null
                            ? null
                            : () => onAnswer!(exercise['id'] as String, i),
                        child: Text(
                          label as String,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ] else if (!blocked && time['earned'] != 0) ...[
          space,
          const Text('Tu as déjà utilisé ton bonus pour cette journée.'),
        ],
      ],
    );
  }
}

class ExerciseCatalog extends StatelessWidget {
  const ExerciseCatalog(this.catalog, {super.key, required this.onRefresh});
  final RowData catalog;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final available = catalog['available'] == true;
    final source = catalog['downloaded'] == true
        ? 'Serveur MDM'
        : 'Intégrée à l’application';
    return Panel(
      child: ListTile(
        leading: const Icon(Icons.menu_book_outlined, color: forest),
        title: const Text('Base d’exercices'),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$source · version ${catalog['version']}'),
            if (catalog['perGrade'] case final int count when count > 0)
              Text(
                '${count ~/ 1000} ${(count % 1000).toString().padLeft(3, '0')} exercices par niveau',
              ),
            LastCheck(catalog),
            Text(
              available
                  ? 'Mise à jour automatique avec Internet.'
                  : 'Aucun serveur MDM configuré.',
            ),
          ],
        ),
        trailing: available
            ? IconButton(
                tooltip: 'Actualiser la base d’exercices',
                onPressed: onRefresh,
                icon: const Icon(Icons.refresh_rounded, color: forest),
              )
            : null,
      ),
    );
  }
}

class TimeSettings extends StatefulWidget {
  const TimeSettings(this.time, {super.key});
  final RowData time;

  @override
  State<TimeSettings> createState() => _TimeSettingsState();
}

class _TimeSettingsState extends State<TimeSettings> {
  final form = GlobalKey<FormState>();
  late final minutes = TextEditingController(text: '${widget.time['minutes']}');
  late final numbers = TextEditingController(
    text: (widget.time['numbers'] as List).join('\n'),
  );
  late bool enabled = widget.time['bonus'] != 0;
  late int level = widget.time['level'] as int;
  late bool repeat = widget.time['repeat'] == true;
  late final bonus = TextEditingController(
    text: widget.time['bonus'] == 0 ? '10' : '${widget.time['bonus']}',
  );

  @override
  void dispose() {
    minutes.dispose();
    numbers.dispose();
    bonus.dispose();
    super.dispose();
  }

  Widget duration(String label, TextEditingController input) => TextFormField(
    controller: input,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(labelText: label, suffixText: 'min'),
    validator: (value) {
      final number = int.tryParse(value ?? '');
      if (number == null || number < 1 || number > 1440) {
        return 'De 1 à 1 440 minutes';
      }
      return null;
    },
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Temps d’écran'),
    content: Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          duration('Durée par jour', minutes),
          const SizedBox(height: 8),
          const Text(
            'Écran déverrouillé uniquement. Si la journée commence à 9 h, le temps revient à 9 h le lendemain.',
          ),
          const SectionTitle('Appels pendant la pause'),
          TextFormField(
            controller: numbers,
            minLines: 2,
            maxLines: 5,
            keyboardType: TextInputType.multiline,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Numéros autorisés',
              hintText: 'Un numéro par ligne',
            ),
            validator: (input) {
              for (final line in (input ?? '').split('\n')) {
                if (line.trim().isEmpty) continue;
                final n = line.replaceAll(RegExp(r'[ .()\-\u00a0\u202f]'), '');
                if (!RegExp(r'^(?:[0-9]{3,15}|\+[1-9][0-9]{2,14})$')
                    .hasMatch(n)) {
                  return 'Vérifiez les numéros';
                }
              }
              return null;
            },
          ),
          const SizedBox(height: 8),
          const Text(
            'Un numéro par ligne. Laissez vide pour les urgences seules.',
          ),
          if (widget.time['filter'] != true) ...[
            const SizedBox(height: 8),
            const Text(
              'Après enregistrement, choisissez « Activer les appels autorisés » dans les réglages.',
              style: TextStyle(color: amber),
            ),
          ],
          const SectionTitle('Exercices'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Gagner du temps'),
            subtitle: const Text('Après 5 bonnes réponses'),
            value: enabled,
            onChanged: (v) => setState(() => enabled = v),
          ),
          if (enabled) ...[
            space,
            DropdownButtonFormField<int>(
              initialValue: level,
              decoration: const InputDecoration(labelText: 'Niveau'),
              items: [
                for (final (i, grade) in _grades.indexed)
                  DropdownMenuItem(value: i, child: Text(grade)),
              ],
              onChanged: (v) => setState(() => level = v!),
            ),
            const SizedBox(height: 8),
            const Text(
              'Les questions alternent entre maths, géographie, SVT, sciences physiques, histoire et anglais.',
            ),
            space,
            duration('Temps gagné', bonus),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Répéter le bonus'),
              subtitle: Text(
                repeat
                    ? 'Une nouvelle série à chaque fin de bonus.'
                    : 'Un seul bonus par journée.',
              ),
              value: repeat,
              onChanged: (v) => setState(() => repeat = v),
            ),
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
          if (!form.currentState!.validate()) return;
          Navigator.pop(context, <String, Object?>{
            'minutes': int.parse(minutes.text),
            'numbers': numbers.text
                .split('\n')
                .where((n) => n.trim().isNotEmpty)
                .toList(),
            'level': level,
            'bonus': enabled ? int.parse(bonus.text) : 0,
            'repeat': enabled && repeat,
          });
        },
        child: const Text('Enregistrer'),
      ),
    ],
  );
}
