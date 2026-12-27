import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';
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
          const _Rules(),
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

class _Rules extends StatelessWidget {
  const _Rules();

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
        'Toutes les 15 minutes depuis le début, même en pause, 10 questions s’ajoutent tant qu’il reste des questions.',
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
  const PunishmentStatus(this.state, {super.key, required this.offline});
  final RowData state;
  final bool offline;

  @override
  State<PunishmentStatus> createState() => _PunishmentStatusState();
}

class _PunishmentStatusState extends State<PunishmentStatus> {
  late Timer timer;
  int tick = 0;

  @override
  void initState() {
    super.initState();
    start();
  }

  void start() {
    tick = 0;
    timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => tick = t.tick * 1000);
    });
  }

  @override
  void didUpdateWidget(PunishmentStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state != oldWidget.state) {
      timer.cancel();
      start();
    }
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final initial = state['minutes'] as int;
    final answered = state['answered'] as int;
    final confirmed = state['total'] as int;
    final waiting = answered == confirmed;
    final left = (state['remaining'] as int) - tick;
    final elapsed = (state['elapsed'] as int) + tick;
    const period = 15 * 60000;
    final total = waiting
        ? confirmed
        : max(confirmed, initial + elapsed ~/ period * 10);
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
          const Padding(padding: EdgeInsets.all(16), child: _Rules()),
        ],
      ),
    );
  }
}
