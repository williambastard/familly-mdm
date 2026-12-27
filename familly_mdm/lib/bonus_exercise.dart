import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'requests.dart';

typedef SubmitAnswer = void Function(String id, Map<String, Object> answer);

class BonusExercise extends StatelessWidget {
  const BonusExercise({
    super.key,
    required this.exercise,
    required this.onAnswer,
  });

  final RowData exercise;
  final SubmitAnswer? onAnswer;

  @override
  Widget build(BuildContext context) {
    final id = exercise['id'] as String;
    final input = exercise['input'];
    final question = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          exercise['question'] as String,
          style: const TextStyle(
            color: ink,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        if (exercise['story'] == null) _Help(exercise),
        space,
        if (input == null)
          LayoutBuilder(builder: _answers)
        else
          _WrittenAnswer(
            numeric: input == 'number',
            submit: onAnswer == null
                ? null
                : (text) => onAnswer!(id, {'text': text}),
          ),
      ],
    );
    if (exercise['story'] == null) return question;
    return _ReadAloud(exercise: exercise, onAnswer: onAnswer, child: question);
  }

  Widget _answers(BuildContext context, BoxConstraints constraints) {
    final choices = (exercise['choices'] as List).cast<String>();
    final paired =
        choices.length == 4 &&
        choices.every((text) => text.length <= 6) &&
        constraints.maxWidth >= 240 &&
        MediaQuery.textScalerOf(context).scale(16) <= 20;
    const gap = 12.0;
    final width = paired
        ? (constraints.maxWidth - gap) / 2
        : constraints.maxWidth;
    final style = OutlinedButton.styleFrom(
      foregroundColor: indigo,
      backgroundColor: const Color(0xfff8f7ff),
      side: const BorderSide(color: Color(0xffcac4f7), width: 1.5),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      textStyle: Theme.of(context).textTheme.labelLarge!
          .copyWith(fontWeight: FontWeight.w800, fontSize: 16),
    );
    return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: [
        for (final (index, label) in choices.indexed)
          SizedBox(
            width: width,
            child: OutlinedButton(
              key: ValueKey((exercise['id'], index)),
              onPressed: onAnswer == null
                  ? null
                  : () =>
                        onAnswer!(exercise['id'] as String, {'choice': index}),
              style: style,
              child: Text(label, textAlign: TextAlign.center),
            ),
          ),
      ],
    );
  }
}

class _Help extends StatefulWidget {
  const _Help(this.exercise);
  final RowData exercise;

  @override
  State<_Help> createState() => _HelpState();
}

class _HelpState extends State<_Help> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final tip = widget.exercise['tip'];
    if (tip is! String) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: () => setState(() => expanded = !expanded),
          icon: const Icon(Icons.lightbulb_outline_rounded),
          label: Text(expanded ? 'Masquer l’aide' : 'Un coup de pouce'),
        ),
        if (expanded)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xfffff6db),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Astuce',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
                Text(tip),
                const SizedBox(height: 8),
                const Text(
                  'Pour retenir',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
                Text(widget.exercise['memory'] as String),
              ],
            ),
          ),
      ],
    );
  }
}

class _WrittenAnswer extends StatefulWidget {
  const _WrittenAnswer({required this.numeric, required this.submit});
  final bool numeric;
  final ValueChanged<String>? submit;

  @override
  State<_WrittenAnswer> createState() => _WrittenAnswerState();
}

class _WrittenAnswerState extends State<_WrittenAnswer> {
  String answer = '';

  bool get valid => widget.numeric
      ? RegExp(r'^[-−]?\d{1,8}$').hasMatch(answer)
      : answer.isNotEmpty;

  void send() {
    if (!valid || widget.submit == null) return;
    FocusScope.of(context).unfocus();
    widget.submit!(answer);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          enabled: widget.submit != null,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          keyboardType: widget.numeric
              ? const TextInputType.numberWithOptions(signed: true)
              : TextInputType.text,
          textInputAction: TextInputAction.done,
          inputFormatters: [LengthLimitingTextInputFormatter(180)],
          decoration: InputDecoration(
            labelText: widget.numeric ? 'Valeur de X' : 'Ta réponse',
            helperText: widget.numeric
                ? 'Écris le nombre seul.'
                : 'Pense aux accents.',
          ),
          onChanged: (value) => setState(() => answer = value.trim()),
          onSubmitted: (_) => send(),
        ),
        space,
        FilledButton.icon(
          onPressed: valid && widget.submit != null ? send : null,
          icon: const Icon(Icons.check_rounded),
          label: const Text('Valider'),
        ),
      ],
    );
  }
}

class _ReadAloud extends StatefulWidget {
  const _ReadAloud({
    required this.exercise,
    required this.onAnswer,
    required this.child,
  });
  final RowData exercise;
  final SubmitAnswer? onAnswer;
  final Widget child;

  @override
  State<_ReadAloud> createState() => _ReadAloudState();
}

class _ReadAloudState extends State<_ReadAloud> {
  static const channel = MethodChannel('org.familly.mdm/reading');
  late final String id = widget.exercise['id'] as String;
  late final words = (widget.exercise['story'] as String).split(' ');
  late int read = widget.exercise['read'] as int;
  String status = 'idle';
  bool get listening =>
      const {'starting', 'listening', 'resuming'}.contains(status);
  bool get finished => read == words.length;

  @override
  void initState() {
    super.initState();
    channel.setMethodCallHandler((call) async {
      final progress = call.arguments as RowData;
      if (!mounted || call.method != 'progress' || progress['id'] != id) return;
      setState(() {
        read = progress['read'] as int;
        status = progress['status'] as String;
      });
    });
  }

  Future<void> start() async {
    setState(() => status = 'permission');
    try {
      final granted = await channel.invokeMethod<bool>('permission', {
        'id': id,
      });
      if (!mounted) return;
      if (granted != true) {
        setState(() => status = 'denied');
        return;
      }
      setState(() => status = 'starting');
      await channel.invokeMethod<void>('start', {'id': id});
    } on PlatformException catch (error) {
      if (mounted) setState(() => status = error.code);
    } on MissingPluginException {
      if (mounted) setState(() => status = 'offline');
    }
  }

  Future<void> stop() async {
    try {
      await channel.invokeMethod<void>('stop', {'id': id});
    } on PlatformException {
      if (mounted) setState(() => status = 'offline');
    }
  }

  @override
  void dispose() {
    channel.setMethodCallHandler(null);
    if (listening) unawaited(stop());
    super.dispose();
  }

  String get instruction => switch (status) {
    'permission' => 'Autorise le micro pour commencer la lecture.',
    'starting' || 'resuming' => 'Préparation de la lecture en français… Attends le signal pour lire.',
    'listening' => 'Je t’écoute. Lis à partir du mot souligné.',
    'denied' => 'Micro non autorisé. Tu peux choisir un autre exercice.',
    'microphone' => 'Micro indisponible. Ferme les autres applications qui utilisent le micro et réessaie.',
    'offline' => 'Impossible de charger la lecture en français. Vérifie l’espace libre ou change d’exercice.',
    'retry' => 'Je n’ai pas bien entendu. Reprends au mot souligné.',
    'paused' => 'Lecture en pause. Reprends au mot souligné.',
    _ => 'Lis à haute voix. Les mots reconnus deviennent verts. Ta voix est traitée sur ce téléphone.',
  };

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onAnswer == null || status == 'permission';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          finished ? 'Bravo, tu as lu toute l’histoire !' : instruction,
          style: const TextStyle(fontWeight: FontWeight.w800, color: ink),
        ),
        const SizedBox(height: 12),
        Text.rich(
          TextSpan(
            children: [
              for (final (index, word) in words.indexed)
                TextSpan(
                  text: index == words.length - 1 ? word : '$word ',
                  style: index < read
                      ? const TextStyle(
                          color: Color(0xff126342),
                          backgroundColor: Color(0xffd4f7df),
                        )
                      : index == read
                      ? const TextStyle(
                          color: indigo,
                          decoration: TextDecoration.underline,
                          fontWeight: FontWeight.w900,
                        )
                      : null,
                ),
            ],
          ),
          style: const TextStyle(fontSize: 19, height: 1.65, color: ink),
        ),
        const SizedBox(height: 12),
        LinearProgressIndicator(value: read / words.length, color: forest),
        const SizedBox(height: 6),
        Text(
          '$read / ${words.length} mots lus',
          style: const TextStyle(color: forest),
        ),
        _Help(widget.exercise),
        if (finished) ...[
          space,
          widget.child,
        ] else ...[
          FilledButton.icon(
            onPressed: disabled
                ? null
                : listening
                ? stop
                : start,
            icon: Icon(listening ? Icons.pause_rounded : Icons.mic_rounded),
            label: Text(
              listening
                  ? 'Pause'
                  : read == 0
                  ? 'Lire à voix haute'
                  : 'Reprendre',
            ),
          ),
          TextButton(
            onPressed: disabled
                ? null
                : () {
                    if (listening) unawaited(stop());
                    widget.onAnswer!(id, {'skipReading': true});
                  },
            child: const Text('Passer sans gagner d’étoile'),
          ),
        ],
      ],
    );
  }
}
