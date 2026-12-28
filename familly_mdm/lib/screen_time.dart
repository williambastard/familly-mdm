import 'dart:math' show min;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bonus_exercise.dart';
import 'components.dart';
import 'countdown.dart';
import 'kid_art.dart';
import 'punishment.dart';
import 'requests.dart';
import 'updates.dart';

const _grades = ['CE2', 'CM1', 'CM2', '6ᵉ', '5ᵉ', '4ᵉ'];
const _defaultQuestions = 20;

int? _seriesPerDay(RowData time) =>
    time['seriesPerDay'] as int? ?? (time['repeat'] == true ? null : 1);

String _renewal(RowData time, {bool forChild = false}) {
  final at = time['renewAt'] as int;
  if (at == 0) {
    return forChild
        ? 'Le compteur démarre quand tu utilises ton téléphone.'
        : 'Le compteur démarrera à la première utilisation.';
  }
  final date = DateTime.fromMillisecondsSinceEpoch(at);
  String two(int value) => value.toString().padLeft(2, '0');
  final prefix = forChild ? 'Ton temps revient' : 'Renouvellement';
  return '$prefix le ${two(date.day)}/${two(date.month)} '
      'à ${date.hour} h ${two(date.minute)}.';
}

// The local profile may have a shorter allowance. Peer activity only reduces
// the shared pool, never that local cap or a bonus earned on this phone.
int displayedTime(RowData time, int elapsed) {
  final local = (time['remaining'] as int) - elapsed;
  final group = time['groupRemaining'] as int?;
  final peers = time['peerCredits'] as List?;
  if (group == null || peers == null) return local;
  final bonus = time['bonusRemaining'] as int? ?? 0;
  final others = peers.cast<int>().fold<int>(
    0,
    (used, credit) => used + min(credit, elapsed),
  );
  return min(local, bonus + group - elapsed - min(others, group));
}

String screenTimeLabel(int milliseconds) {
  final seconds = milliseconds > 0 ? (milliseconds + 999) ~/ 1000 : 0;
  final hours = seconds ~/ 3600;
  final minutes = seconds ~/ 60 % 60;
  final prefix = hours > 0 ? '$hours h ' : '';
  return '$prefix$minutes min ${(seconds % 60).toString().padLeft(2, '0')} s';
}

// Show completed seconds of use alongside the rounded-up remaining time.
String usedTimeLabel(int milliseconds) =>
    'Temps utilisé · ${screenTimeLabel(milliseconds ~/ 1000 * 1000)}';

// Local devices publish a fresh encrypted sample on transitions and regularly
// while counting. Never keep spending a stale sample during a disconnection.
class LocalTimeLabel extends StatefulWidget {
  const LocalTimeLabel(this.sample, {super.key, this.now = DateTime.now});
  final RowData sample;
  final DateTime Function() now;

  @override
  State<LocalTimeLabel> createState() => _LocalTimeLabelState();
}

class _LocalTimeLabelState extends State<LocalTimeLabel> {
  final ticker = CountdownTicker();
  int get age => ticker.elapsed;
  bool get recent => age >= -10000 && age < 60000;

  @override
  void initState() {
    super.initState();
    restart();
  }

  @override
  void didUpdateWidget(LocalTimeLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sample['sampledAt'] != oldWidget.sample['sampledAt'] ||
        widget.sample['counting'] != oldWidget.sample['counting'] ||
        widget.sample['remaining'] != oldWidget.sample['remaining']) {
      restart();
    }
  }

  void restart() {
    final sample = widget.sample;
    ticker.start(
      initial:
          widget.now().millisecondsSinceEpoch - (sample['sampledAt'] as int),
      nextDelay: (age) {
        if (age < -10000 || age >= 60000) return null;
        final remaining = (sample['remaining'] as int) - age;
        if (sample['counting'] != true || remaining <= 0) return 60000 - age;
        if (age < 0) return -age;
        var delay = min(nextSecond(remaining), 60000 - age);
        if (sample['used'] case final int used) {
          delay = min(delay, 1000 - (used + age) % 1000);
        }
        return delay;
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
    final running = widget.sample['counting'] == true;
    final remaining = widget.sample['remaining'] as int;
    if (!recent) {
      return Text(
        running
            ? 'En attente d’une mesure récente'
            : 'Dernière mesure · ${screenTimeLabel(remaining)}',
      );
    }
    final elapsed = running ? age.clamp(0, remaining) : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${running ? 'En direct' : 'En pause'} · ${screenTimeLabel(remaining - elapsed)}',
          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        ),
        if (widget.sample['used'] case final int used)
          Text(usedTimeLabel(used + elapsed)),
      ],
    );
  }
}

/// Only animates the display. Android owns the clock and decides when to lock.
class RemainingTime extends StatefulWidget {
  const RemainingTime(
    this.time, {
    super.key,
    required this.paused,
    required this.guarded,
  });
  final RowData time;
  final bool paused;
  final bool guarded;

  @override
  State<RemainingTime> createState() => _RemainingTimeState();
}

class _RemainingTimeState extends State<RemainingTime> {
  final ticker = CountdownTicker();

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
    ticker.cancel();
    final time = widget.time;
    if (widget.paused || time['counting'] == false || time['renewAt'] == 0) {
      return;
    }
    ticker.start(
      initial: sampleAge(time['sampledAt']),
      nextDelay: (elapsed) {
        final left = displayedTime(time, elapsed);
        if (left <= 0) return null;
        var delay = nextSecond(left);
        if (time['peerCredits'] case final List peers when peers.isNotEmpty) {
          // A peer may stop before the local cap is reached. Find the first
          // change using the same bonus and cap calculation as the label.
          final target = left - delay;
          var low = 1;
          while (low < delay) {
            final mid = (low + delay) ~/ 2;
            if (displayedTime(time, elapsed + mid) <= target) {
              delay = mid;
            } else {
              low = mid + 1;
            }
          }
        }
        return delay;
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
    final time = widget.time;
    final ms = displayedTime(time, ticker.elapsed);
    final seconds = ms > 0 ? (ms + 999) ~/ 1000 : 0;
    final bonus = time['earned'] as int;
    final bonusLabel = bonus % 60000 == 0
        ? '${bonus ~/ 60000} min'
        : screenTimeLabel(bonus);
    if (!widget.paused) {
      final total = (time['minutes'] as int) * 60000 + bonus;
      final low = seconds <= 300;
      final statusColor = widget.guarded ? forest : amber;
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: KidSky(
          footer: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    time['shared'] == true ? '${time['minutes']} min • Tous tes appareils' : '${time['minutes']} min par jour',
                    style: const TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (bonus > 0)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xffffefbb),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 3,
                        ),
                        child: Text(
                          time['shared'] == true
                              ? 'Bonus +$bonusLabel sur cet appareil'
                              : 'Bonus +$bonusLabel',
                          style: const TextStyle(
                            color: Color(0xff7d4806),
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _renewal(time, forChild: true),
                style: const TextStyle(color: Color(0xff485c78), fontSize: 13),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    widget.guarded
                        ? Icons.verified_user_outlined
                        : Icons.info_outline,
                    size: 18,
                    color: statusColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.guarded
                          ? 'Ton parent valide tes demandes'
                          : 'Contrôle désactivé',
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Ton temps restant',
                style: TextStyle(
                  color: ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  _TimePart('${seconds ~/ 60}', 'min'),
                  _TimePart((seconds % 60).toString().padLeft(2, '0'), 's'),
                ],
              ),
              const SizedBox(height: 13),
              LinearProgressIndicator(
                value: total > 0 ? (ms / total).clamp(0, 1) : 0,
                minHeight: 12,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: Colors.white,
                color: low ? const Color(0xffc95118) : indigo,
                semanticsLabel: 'Temps restant',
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
        subtitle: time['shared'] == true
            ? Text('Temps partagé · ${_renewal(time)}')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${time['minutes']} min par jour${bonus == 0 ? '' : ' + $bonusLabel de bonus'}',
                  ),
                  if (time['used'] case final int used) Text(usedTimeLabel(used)),
                  Text(_renewal(time)),
                ],
              ),
      ),
    );
  }
}

// Keep the unit beside its number, even when large text puts seconds on a new line.
class _TimePart extends StatelessWidget {
  const _TimePart(this.number, this.unit);
  final String number;
  final String unit;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text.rich(
      TextSpan(
        text: number,
        children: [
          TextSpan(
            text: ' $unit',
            style: const TextStyle(fontSize: 18, letterSpacing: 0),
          ),
        ],
      ),
      style: const TextStyle(
        color: ink,
        fontSize: 38,
        height: 1.1,
        fontWeight: FontWeight.w900,
        letterSpacing: -1.6,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    ),
  );
}

class TimeOut extends StatelessWidget {
  const TimeOut(
    this.time, {
    super.key,
    required this.onAnswer,
    required this.onCall,
    required this.onEmergency,
    this.unlock,
  });
  final RowData time;
  final SubmitAnswer? onAnswer;
  final ValueChanged<String> onCall;
  final VoidCallback onEmergency;
  final Widget? unlock;

  @override
  Widget build(BuildContext context) {
    final blocked = time['accessBlocked'] == true;
    final punishment = blocked || unlock != null
        ? null
        : time['punishment'] as RowData?;
    final waiting = time['waitingForTime'] == true && !blocked;
    final checking = time['checkingTime'] == true && !blocked;
    final exercise = blocked || unlock != null ? null : time['exercise'] as RowData?;
    final numbers = (time['numbers'] as List).cast<String>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!blocked && unlock != null)
          unlock!
        else if (punishment != null)
          PunishmentStatus(
            punishment,
            offline: time['punishmentOffline'] == true,
          )
        else KidSky(
          sleepy: true,
          footer: Text(
            blocked
                ? 'Ton parent peut te redonner accès à distance.'
                : checking ? 'Ton temps est partagé entre tes appareils.'
                : waiting ? 'Le compteur commun reprendra dès la reconnexion.'
                : _renewal(time, forChild: true),
            style: const TextStyle(color: ink, fontWeight: FontWeight.w600),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                blocked ? 'Accès bloqué'
                    : checking ? 'Vérification en cours'
                    : waiting ? 'Connexion requise' : 'Time Out !',
                style: const TextStyle(
                  color: ink,
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.7,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                blocked
                    ? 'Ton parent a mis le téléphone en pause.'
                    : checking ? 'Je vérifie le temps qu’il te reste aujourd’hui.'
                    : waiting ? 'Vérifie ta connexion avec ton parent.' : 'C’est l’heure de faire une pause.',
                style: const TextStyle(
                  color: ink,
                  fontSize: 16,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        if (numbers.isNotEmpty) const SectionTitle('Appels') else space,
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xffa02e37),
            backgroundColor: const Color(0xfffff1ef),
            side: const BorderSide(color: Color(0xffffbeb9)),
          ),
          onPressed: onEmergency,
          icon: const Icon(Icons.emergency_rounded),
          label: const Text('Appel d’urgence'),
        ),
        if (time['filter'] == true)
          for (final number in numbers)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: indigo),
                onPressed: () => onCall(number),
                icon: const Icon(Icons.phone_in_talk_rounded),
                label: Text(number),
              ),
            )
        else if (numbers.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Ton parent doit activer les appels autorisés.'),
          ),
        const SizedBox(height: 20),
        if (exercise != null)
          _QuizCard(time: time, exercise: exercise, onAnswer: onAnswer)
        else if (punishment == null &&
            !blocked &&
            !waiting &&
            !checking &&
            (time['completedSeries'] ?? time['earned']) != 0) ...[
          Text(
            (time['completedSeries'] as int? ?? 1) > 1
                ? 'Tu as utilisé tous tes bonus pour cette journée.'
                : 'Tu as déjà utilisé ton bonus pour cette journée.',
          ),
          space,
        ],
        if (punishment != null)
          const Panel(
            child: Padding(padding: EdgeInsets.all(16), child: PunishmentRules()),
          ),
      ],
    );
  }
}

class _QuizCard extends StatefulWidget {
  const _QuizCard({
    required this.time,
    required this.exercise,
    required this.onAnswer,
  });

  final RowData time;
  final RowData exercise;
  final SubmitAnswer? onAnswer;

  @override
  State<_QuizCard> createState() => _QuizCardState();
}

class _QuizCardState extends State<_QuizCard> {
  @override
  void didUpdateWidget(_QuizCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.exercise['id'] == oldWidget.exercise['id']) return;
    // After a long story the top of the next exercise can be above the screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Scrollable.ensureVisible(
          context,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final time = widget.time;
    final exercise = widget.exercise;
    final punishment = time['punishment'] as RowData?;
    final done = (punishment?['answered'] ?? time['successes']) as int;
    final goal = time['questionsPerSeries'] as int? ?? _defaultQuestions;
    final limit = _seriesPerDay(time);
    final series = (time['completedSeries'] as int? ?? 0) + 1;
    final number = time['questionNumber'] as int? ?? done + 1;
    final total = time['questionCount'] as int? ?? goal;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (punishment == null) ColoredBox(
            color: kidLilac,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    limit == null
                        ? 'Série $series'
                        : 'Série $series sur $limit',
                    style: const TextStyle(
                      color: indigo,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'Gagne ${time['bonus']} min',
                    style: const TextStyle(
                      color: ink,
                      fontSize: 21,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  if (time['shared'] == true)
                    const Text('Ce bonus est valable sur cet appareil uniquement.'),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        done > 0
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        color: done > 0 ? kidGold : indigo,
                        size: 26,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          goal == 1
                              ? '$done / 1 bonne réponse'
                              : '$done / $goal bonnes réponses',
                          style: const TextStyle(
                            color: indigo,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: done / goal,
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(8),
                    backgroundColor: Colors.white,
                    color: indigo,
                    semanticsLabel: 'Progression dans la série',
                  ),
                ],
              ),
            ),
          ),
          if (time['lastSolution'] case final String solution when punishment == null)
            Semantics(
              liveRegion: true,
              child: ColoredBox(
                color: const Color(0xfffff6db),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Correction · +1 question',
                        style: const TextStyle(
                          color: amber,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'La bonne réponse était « $solution ».',
                        style: const TextStyle(
                          color: ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  punishment == null ? 'Question $number sur $total' : 'Question $number',
                  style: const TextStyle(
                    color: ink,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  '${exercise['subject']}  ·  ${_grades[time['level'] as int]}',
                  style: const TextStyle(
                    color: indigo,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                BonusExercise(
                  key: ValueKey(exercise['id']),
                  exercise: exercise,
                  onAnswer: widget.onAnswer,
                ),
              ],
            ),
          ),
        ],
      ),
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

class ResetTimeDialog extends StatefulWidget {
  const ResetTimeDialog({
    super.key,
    required this.profiles,
    required this.minutes,
    this.device,
  });

  final List<RowData> profiles;
  final int minutes;
  final String? device;

  @override
  State<ResetTimeDialog> createState() => _ResetTimeDialogState();
}

class _ResetTimeDialogState extends State<ResetTimeDialog> {
  // The Android command uses slot zero only when there are no profiles.
  late int? slot = widget.profiles.length <= 1 ? widget.profiles.length : null;

  @override
  Widget build(BuildContext context) {
    final selected = slot;
    final profile = selected == null || selected == 0
        ? null
        : widget.profiles[selected - 1];
    final minutes = profile?['minutes'] ?? widget.minutes;
    return AlertDialog(
      scrollable: true,
      title: const Text('Réinitialiser le compteur ?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.device ?? 'Sur cet appareil'),
          if (widget.profiles.length > 1)
            DropdownButtonFormField<int>(
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Profil enfant'),
              items: [
                for (final (index, child) in widget.profiles.indexed)
                  DropdownMenuItem(
                    value: index + 1,
                    child: Text(child['name'] as String),
                  ),
              ],
              onChanged: (value) => setState(() => slot = value),
            ),
          space,
          const Text('Le temps utilisé aujourd’hui sera remis à zéro.'),
          if (selected != null)
            Text(
              profile == null
                  ? 'Les $minutes min du jour seront à nouveau disponibles.'
                  : 'Le compteur de ${profile['name']} reviendra à $minutes min. '
                      'Un éventuel quota partagé reste applicable.',
            ),
          const Text(
            'Les bonus restants s’ajoutent à cette durée. L’heure de renouvellement et les blocages restent inchangés.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: selected == null
              ? null
              : () => Navigator.pop(context, selected),
          child: const Text('Réinitialiser'),
        ),
      ],
    );
  }
}

String seriesSummary(RowData time) {
  final level = time['level'];
  final grade = level is int && level >= 0 && level < _grades.length
      ? _grades[level]
      : 'Niveau à choisir';
  if (time['bonus'] == 0) return '$grade · Bonus désactivés';
  final questions = time['questionsPerSeries'] ?? _defaultQuestions;
  final limit = _seriesPerDay(time);
  final daily = switch (limit) {
    null => 'Séries illimitées',
    1 => '1 série par jour',
    _ => '$limit séries par jour',
  };
  return '$grade · $questions ${questions == 1 ? 'question' : 'questions'} · +${time['bonus']} min\n$daily';
}

// Both platforms require full settings. Copy only editable fields from the
// target and leave out the daily cap when switching to unlimited series.
Map<String, Object?> timeSettingsWith(
  RowData target,
  Map<String, Object?> changes,
) => {
  for (final key in const [
    'minutes',
    'numbers',
    'level',
    'bonus',
    'repeat',
    'questionsPerSeries',
    'seriesPerDay',
  ])
    if (target.containsKey(key) &&
        !(key == 'seriesPerDay' && changes['repeat'] == true))
      key: target[key],
  ...changes,
};

Widget _numberField(
  String label,
  TextEditingController input, {
  bool duration = false,
}) => TextFormField(
  controller: input,
  keyboardType: TextInputType.number,
  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
  decoration: InputDecoration(
    labelText: label,
    suffixText: duration ? 'min' : null,
  ),
  validator: (value) {
    final number = int.tryParse(value ?? '');
    if (number == null || number < 1 || number > (duration ? 1440 : 999)) {
      return duration ? 'De 1 à 1 440 minutes' : 'De 1 à 999';
    }
    return null;
  },
);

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
  @override
  void dispose() {
    minutes.dispose();
    numbers.dispose();
    super.dispose();
  }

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
          _numberField('Durée par jour', minutes, duration: true),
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
              'Après enregistrement, choisissez « Activer les appels autorisés » dans Enfants sur l’Android de l’enfant.',
              style: TextStyle(color: amber),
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
          });
        },
        child: const Text('Enregistrer'),
      ),
    ],
  );
}

class SeriesSettings extends StatefulWidget {
  const SeriesSettings(this.time, {super.key});
  final RowData time;

  @override
  State<SeriesSettings> createState() => _SeriesSettingsState();
}

class _SeriesSettingsState extends State<SeriesSettings> {
  final form = GlobalKey<FormState>();
  late bool enabled = widget.time['bonus'] != 0;
  late int level = widget.time['level'] as int;
  late bool unlimited = _seriesPerDay(widget.time) == null;
  late final questions = TextEditingController(
    text: '${widget.time['questionsPerSeries'] ?? _defaultQuestions}',
  );
  late final series = TextEditingController(
    text: '${_seriesPerDay(widget.time) ?? 1}',
  );
  late final bonus = TextEditingController(
    text: widget.time['bonus'] == 0 ? '10' : '${widget.time['bonus']}',
  );

  @override
  void dispose() {
    bonus.dispose();
    questions.dispose();
    series.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Séries d’exercices'),
    content: Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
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
          const Text('Ce niveau s’applique aux bonus et au mode punition.'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Gagner du temps'),
            subtitle: const Text(
              'Chaque bonne réponse rapporte une étoile. Chaque erreur ajoute une question.',
            ),
            value: enabled,
            onChanged: (v) => setState(() => enabled = v),
          ),
          if (enabled) ...[
            const SizedBox(height: 8),
            const Text(
              'Les exercices alternent entre français, maths, géographie, SVT, sciences physiques, histoire et anglais. La lecture à voix haute utilise le micro. La reconnaissance du français fonctionne hors ligne.',
            ),
            space,
            _numberField('Questions par série', questions),
            space,
            if (!unlimited) _numberField('Séries bonus par jour', series),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Séries illimitées'),
              value: unlimited,
              onChanged: (v) => setState(() => unlimited = v),
            ),
            _numberField('Temps gagné par série', bonus, duration: true),
            const SizedBox(height: 8),
            const Text(
              'La série suivante est disponible quand le temps gagné est écoulé. '
              'Le nombre de séries se renouvelle avec le temps d’écran. '
              'Avec un planning partagé, chaque appareil a ses propres séries et garde les minutes gagnées.',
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
            'level': level,
            'bonus': enabled ? int.parse(bonus.text) : 0,
            'questionsPerSeries': enabled
                ? int.parse(questions.text)
                : widget.time['questionsPerSeries'] ?? _defaultQuestions,
            if (!unlimited)
              'seriesPerDay': enabled
                  ? int.parse(series.text)
                  : _seriesPerDay(widget.time) ?? 1,
            'repeat': unlimited,
          });
        },
        child: const Text('Enregistrer'),
      ),
    ],
  );
}
