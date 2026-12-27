import 'dart:math' show max, min;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'countdown.dart';
import 'family.dart' show FamilyClock;
import 'requests.dart';

class PunishmentDialog extends StatefulWidget {
  const PunishmentDialog({super.key, required this.name});
  final String name;

  @override
  State<PunishmentDialog> createState() => _PunishmentDialogState();
}

class _PunishmentDialogState extends State<PunishmentDialog> {
  int hours = 0;
  int minutes = 15;

  Widget field(String label, int initial, ValueChanged<int> update) =>
      TextFormField(
        initialValue: '$initial',
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(2),
        ],
        decoration: InputDecoration(labelText: label),
        onChanged: (value) => setState(() => update(int.tryParse(value) ?? 0)),
      );

  @override
  Widget build(BuildContext context) {
    final total = hours * 60 + minutes;
    final valid = total >= 1 && total <= 1440 && minutes < 60;
    return AlertDialog(
      scrollable: true,
      title: Text('Mode punition · ${widget.name}'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Durée de départ'),
          space,
          Row(
            children: [
              Expanded(child: field('Heures', 0, (v) => hours = v)),
              const SizedBox(width: 12),
              Expanded(child: field('Minutes', 15, (v) => minutes = v)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            valid
                ? _initialCount(total)
                : minutes >= 60
                ? 'Saisissez de 0 à 59 dans le champ Minutes.'
                : 'Choisissez une durée de 1 minute à 24 heures.',
            style: TextStyle(
              color: valid ? indigo : amber,
              fontWeight: FontWeight.w900,
            ),
          ),
          space,
          const PunishmentRules(),
          space,
          const Text(
            'Le décompte démarre dès le lancement. Les Android entièrement gérés de cet enfant partagent la progression. Une connexion au relais est nécessaire.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: valid ? () => Navigator.pop(context, total) : null,
          child: const Text('Lancer la punition'),
        ),
      ],
    );
  }
}

String _initialCount(int minutes) =>
    minutes == 1 ? '1 question au départ' : '$minutes questions au départ';

class PunishmentRules extends StatelessWidget {
  const PunishmentRules({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Règles de la punition',
        style: TextStyle(fontWeight: FontWeight.w900),
      ),
      SizedBox(height: 4),
      Text('Une question par minute prévue au départ. Chaque réponse compte.'),
      SizedBox(height: 6),
      Text(
        'Bonne réponse · −1 minute',
        style: TextStyle(color: forest, fontWeight: FontWeight.w800),
      ),
      Text(
        'Mauvaise réponse · +1 minute',
        style: TextStyle(color: amber, fontWeight: FontWeight.w800),
      ),
      SizedBox(height: 6),
      Text(
        'Toutes les 15 minutes écoulées depuis le début, 10 questions s’ajoutent, même pendant une pause. Les ajouts cessent dès la dernière réponse.',
      ),
      SizedBox(height: 6),
      Text(
        'La punition se termine quand toutes les réponses sont données et que le compteur est à zéro.',
      ),
    ],
  );
}

String _clock(int ms) {
  final seconds = (max(0, ms) + 999) ~/ 1000;
  String two(int value) => value.toString().padLeft(2, '0');
  final hours = seconds ~/ 3600;
  return '${hours > 0 ? '$hours h ' : ''}${two(seconds ~/ 60 % 60)} min ${two(seconds % 60)} s';
}

/// This ticker estimates the display only. The relay validates the next
/// question and releases all screens together when both conditions are met.
class PunishmentStatus extends StatefulWidget {
  const PunishmentStatus(this.state, {super.key, required this.offline})
    : parent = false,
      clock = null;
  const PunishmentStatus.parent(
    this.state, {
    super.key,
    required this.offline,
    this.clock,
  }) : parent = true;
  final FamilyClock? clock;
  final RowData state;
  final bool offline;
  final bool parent;

  @override
  State<PunishmentStatus> createState() => _PunishmentStatusState();
}

class _PunishmentStatusState extends State<PunishmentStatus> {
  static const period = 15 * 60000;
  final ticker = CountdownTicker();
  late int remaining;
  late int sinceStart;

  @override
  void initState() {
    super.initState();
    start();
  }

  void start() {
    final state = widget.state;
    if (widget.parent) {
      final now =
          widget.clock?.serverTime ?? DateTime.now().millisecondsSinceEpoch;
      remaining = (state['deadline'] as int) - now;
      sinceStart = now - (state['started'] as int);
    } else {
      remaining = state['remaining'] as int;
      sinceStart = state['elapsed'] as int;
    }
    final waiting = state['answered'] == state['total'];
    ticker.start(
      initial: widget.clock?.elapsed ?? sampleAge(state['sampledAt']),
      nextDelay: (tick) {
        final left = remaining - tick;
        if (waiting && left <= 0) return null;
        final untilPeriod = period - (sinceStart + tick) % period;
        final next = left > 0 ? nextSecond(left) : untilPeriod;
        if (waiting) return next;
        return min(next, widget.parent ? untilPeriod : nextSecond(untilPeriod));
      },
      redraw: () => setState(() {}),
    );
  }

  @override
  void didUpdateWidget(PunishmentStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state != oldWidget.state || widget.clock != oldWidget.clock) {
      start();
    }
  }

  @override
  void dispose() {
    ticker.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final initial = state['minutes'] as int;
    final answered = state['answered'] as int;
    final confirmed = state['total'] as int;
    final waiting = answered == confirmed;
    final left = remaining - ticker.elapsed;
    final elapsed = sinceStart + ticker.elapsed;
    final total = waiting
        ? confirmed
        : max(confirmed, initial + elapsed ~/ period * 10);
    if (widget.parent) {
      final status = widget.offline
          ? 'En attente du relais'
          : left > 0
          ? _clock(left)
          : waiting
          ? 'Vérification en cours'
          : 'Temps écoulé';
      return Text(
        '$answered / $total questions · $status\nArrêter la punition',
      );
    }
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: kidLilac,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Mode punition',
                    style: TextStyle(
                      color: indigo,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    _clock(left),
                    semanticsLabel: 'Temps restant ${_clock(left)}',
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '$answered / $total questions',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: answered / total,
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(8),
                    color: indigo,
                    backgroundColor: Colors.white,
                  ),
                  const SizedBox(height: 8),
                  if (total > initial)
                    Text('${_initialCount(initial)} · +${total - initial}'),
                  if (waiting)
                    Text(
                      left > 0
                          ? 'Tu as répondu à tout. Attends la fin du décompte. Aucune question ne sera ajoutée.'
                          : 'Vérification de la fin de la punition…',
                    )
                  else ...[
                    if (left <= 0)
                      const Text(
                        'Temps écoulé. Termine les questions restantes.',
                      ),
                    Text(
                      '+10 questions dans ${_clock(period - elapsed % period)}',
                    ),
                  ],
                  if (widget.offline)
                    const Text(
                      'Connexion au relais nécessaire pour confirmer ta progression.',
                      style: TextStyle(color: amber),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
