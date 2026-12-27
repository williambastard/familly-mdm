import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'kid_art.dart' show FoxMascot;
import 'palette.dart';

export 'palette.dart';

const space = SizedBox(height: 16);
const pageWidth = 640.0;

double pageGutter(double width) => switch (width) {
  < 360 => 12,
  < 380 => 16,
  < 600 => 20,
  _ => 24,
};

ThemeData familyTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: indigo).copyWith(
    primary: indigo,
    onPrimary: Colors.white,
    surface: Colors.white,
    onSurface: ink,
    onSurfaceVariant: const Color(0xff52627b),
    secondaryContainer: lavender,
    onSecondaryContainer: indigo,
    outline: const Color(0xff868da9),
    outlineVariant: const Color(0xffe2e5f1),
  );
  return ThemeData(
    fontFamily: 'Nunito',
    textTheme: const TextTheme(
      titleMedium: TextStyle(fontWeight: FontWeight.w800),
      labelLarge: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
      bodyMedium: TextStyle(fontWeight: FontWeight.w600, height: 1.4),
    ),
    colorScheme: scheme,
    scaffoldBackgroundColor: paper,
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      titleTextStyle: const TextStyle(
        fontFamily: 'Nunito',
        fontSize: 22,
        height: 1.2,
        fontWeight: FontWeight.w800,
        color: ink,
      ),
    ),
    appBarTheme: const AppBarTheme(
      centerTitle: false,
      backgroundColor: paper,
      foregroundColor: ink,
      scrolledUnderElevation: 0,
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
      horizontalTitleGap: 12,
      minVerticalPadding: 12,
      titleTextStyle: TextStyle(
        fontFamily: 'Nunito',
        color: ink,
        fontSize: 16,
        height: 1.3,
        fontWeight: FontWeight.w800,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: 'Nunito',
        color: Color(0xff52627b),
        fontSize: 14,
        height: 1.4,
        fontWeight: FontWeight.w600,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xffc8cde0)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 50),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 50),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        side: const BorderSide(color: Color(0xffbdc1e3)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: lavender,
      height: 74,
    ),
  );
}

class BannerPanel extends StatelessWidget {
  const BannerPanel(
    this.title,
    this.subtitle, {
    super.key,
    this.warning = false,
    this.icon = Icons.shield_outlined,
  });
  final String title;
  final String subtitle;
  final bool warning;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final fg = warning ? const Color(0xff69380d) : Colors.white;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        color: warning ? const Color(0xffffe8c9) : null,
        gradient: warning
            ? null
            : const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [ink, Color(0xff343e8a), indigo],
              ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: fg,
                    fontSize: 23,
                    letterSpacing: -.6,
                    height: 1.15,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 9),
                Text(
                  subtitle,
                  style: TextStyle(
                    height: 1.4,
                    color: warning ? fg : const Color(0xffe7edff),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: warning ? Colors.white54 : Colors.white12,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, size: 28, color: warning ? amber : Colors.white),
          ),
        ],
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: Color(0xffe0e4f0)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: child,
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 12),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 19,
        height: 1.25,
        color: ink,
        fontWeight: FontWeight.w900,
        letterSpacing: -.4,
      ),
    ),
  );
}

class FamilyShield extends StatelessWidget {
  const FamilyShield({super.key, this.size = 34});
  final double size;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      Icon(Icons.shield_rounded, size: size, color: indigo),
      Padding(
        padding: EdgeInsets.only(bottom: size * .09),
        child: Icon(
          Icons.favorite_rounded,
          size: size * .47,
          color: Colors.white,
        ),
      ),
    ],
  );
}

class _RoleChoice extends StatelessWidget {
  const _RoleChoice({
    required this.parent,
    required this.selected,
    required this.onTap,
  });
  final bool parent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    inMutuallyExclusiveGroup: true,
    child: Material(
      color: parent ? kidLilac : const Color(0xffddf4ff),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(
          color: selected ? indigo : Colors.transparent,
          width: 2,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (parent)
                    const Center(child: FamilyShield(size: 62))
                  else
                    const Center(child: FoxMascot(size: 62)),
                  const SizedBox(height: 8),
                  Text(
                    parent ? 'Parent' : 'Enfant',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 17,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              const Positioned(
                top: 9,
                right: 9,
                child: Icon(
                  Icons.check_circle_rounded,
                  color: indigo,
                  size: 20,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class EntryForm extends StatefulWidget {
  const EntryForm({
    super.key,
    required this.create,
    required this.owner,
    required this.parentChoice,
    this.parentOnly = false,
    this.familySetup = false,
    this.unlockDevice,
    required this.onRoleChanged,
    required this.onSubmit,
  });
  final bool create;
  final bool owner;
  final bool? parentChoice;
  final bool parentOnly;
  final bool familySetup;
  final VoidCallback? unlockDevice;
  final ValueChanged<bool> onRoleChanged;
  final void Function(
    String password,
    bool parent,
    bool cleanup, {
    required bool createFamily,
    required bool aptoide,
  })
  onSubmit;
  @override
  State<EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<EntryForm> {
  final password = TextEditingController();
  final confirm = TextEditingController();
  bool get chooseRole => widget.create && !widget.owner && !widget.parentOnly;
  bool get needsRole => chooseRole && widget.parentChoice == null;
  bool get asParent =>
      widget.parentOnly || (chooseRole && widget.parentChoice == true);
  bool get canCreateFamily => widget.familySetup && asParent;
  bool cleanup = true;
  bool aptoide = true;
  bool obscure = true;
  String? error;

  @override
  void dispose() {
    password.dispose();
    confirm.dispose();
    super.dispose();
  }

  void submit({bool createFamily = false}) {
    if (needsRole) return;
    if (widget.create &&
        (password.text.trim().isEmpty ||
            password.text.length < 10 ||
            password.text.length > 128)) {
      setState(
        () => error = 'Choisissez un mot de passe de 10 à 128 caractères.',
      );
    } else if (widget.create && password.text != confirm.text) {
      setState(() => error = 'Les deux mots de passe sont différents.');
    } else {
      final value = password.text;
      password.clear();
      confirm.clear();
      FocusScope.of(context).unfocus();
      setState(() {
        error = null;
        obscure = true;
      });
      widget.onSubmit(
        value,
        asParent,
        cleanup,
        createFamily: createFamily,
        aptoide: aptoide,
      );
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BannerPanel(
        !widget.create
            ? 'Espace parent'
            : widget.owner
            ? 'Téléphone de l’enfant'
            : 'Bienvenue en famille',
        !widget.create
            ? widget.unlockDevice == null
                  ? 'Saisissez le mot de passe administrateur pour gérer les demandes et les réglages.'
                  : 'Utilisez la biométrie, le code du téléphone ou votre mot de passe administrateur.'
            : widget.owner
            ? 'Android a confié la gestion de ce téléphone à Familly MDM. Seul le mode Enfant est disponible.'
            : widget.parentOnly
            ? 'Créez un mot de passe pour protéger votre espace parent sur ce téléphone.'
            : 'Choisissez le rôle de ce téléphone, puis créez votre mot de passe administrateur.',
        icon: widget.create ? Icons.home_outlined : Icons.lock_outline,
      ),
      if (chooseRole) ...[
        const SectionTitle('À qui est ce téléphone ?'),
        Row(
          children: [
            for (final parent in [false, true]) ...[
              if (parent) const SizedBox(width: 12),
              Expanded(
                child: _RoleChoice(
                  parent: parent,
                  selected: widget.parentChoice == parent,
                  onTap: () {
                    if (widget.parentChoice != parent) {
                      widget.onRoleChanged(parent);
                    }
                  },
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (widget.parentChoice case final bool parent)
          Text(
            parent
                ? 'Mode Parent · Associez le téléphone de votre enfant pour répondre à ses demandes.'
                : 'Mode limité · Ce téléphone pourra envoyer des demandes au parent. Les installations resteront possibles.',
            style: TextStyle(color: parent ? forest : amber, height: 1.4),
          ),
      ],
      if (widget.familySetup && !needsRole) ...[
        space,
        Text(
          canCreateFamily
              ? 'Premier parent ? Créez un code Famille à partager avec les autres appareils.'
              : 'Sur le téléphone parent, créez un code Famille ou retrouvez-le dans Téléphones → Code Famille.',
        ),
      ],
      if (widget.create && widget.owner) ...[
        space,
        Panel(
          child: SwitchListTile(
            title: const Text('Nettoyer ce téléphone'),
            subtitle: const Text(
              'Les applications non indispensables et leurs données seront supprimées définitivement. Le Play Store, la supervision Google, la galerie et l’appareil photo seront conservés. Certaines applications préinstallées seront masquées.',
            ),
            value: cleanup,
            onChanged: (v) => setState(() => cleanup = v),
          ),
        ),
        Panel(
          child: SwitchListTile(
            title: const Text('Utiliser Aptoide'),
            subtitle: const Text(
              'Familly installera automatiquement la boutique Aptoide sur ce téléphone. Chaque application demandée par l’enfant nécessitera votre accord.',
            ),
            value: aptoide,
            onChanged: (value) => setState(() => aptoide = value),
          ),
        ),
        const Text(
          '30 minutes par jour par défaut. Configurez la durée et les appels dans les réglages parent.',
          style: TextStyle(color: forest, height: 1.4),
        ),
      ],
      if (!needsRole) ...[
        const SizedBox(height: 24),
        if (widget.unlockDevice != null) ...[
          FilledButton.icon(
            onPressed: widget.unlockDevice,
            icon: const Icon(Icons.fingerprint),
            label: const Text('Déverrouiller avec le téléphone'),
          ),
          space,
        ],
        TextField(
          controller: password,
          obscureText: obscure,
          enableSuggestions: false,
          autocorrect: false,
          textInputAction: widget.create
              ? TextInputAction.next
              : TextInputAction.done,
          onSubmitted: widget.create ? null : (_) => submit(),
          decoration: InputDecoration(
            labelText: 'Mot de passe administrateur',
            helperText: widget.create ? '10 à 128 caractères' : null,
            suffixIcon: IconButton(
              tooltip: obscure ? 'Afficher' : 'Masquer',
              onPressed: () => setState(() => obscure = !obscure),
              icon: Icon(
                obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
        if (widget.create) ...[
          space,
          TextField(
            controller: confirm,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Confirmer le mot de passe',
            ),
            onSubmitted: (_) => submit(createFamily: canCreateFamily),
          ),
        ],
        if (error != null) ...[
          space,
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        space,
        if (canCreateFamily) ...[
          FilledButton.icon(
            onPressed: () => submit(createFamily: true),
            icon: const Icon(Icons.add),
            label: const Text('Créer un code Famille'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: submit,
            child: const Text('J’ai déjà un code'),
          ),
        ] else
          FilledButton(
            onPressed: submit,
            child: Text(
              widget.familySetup
                  ? 'Continuer vers le code Famille'
                  : widget.create
                  ? 'Créer le compte'
                  : 'Déverrouiller',
            ),
          ),
      ],
    ],
  );
}

class Prompt extends StatefulWidget {
  const Prompt(
    this.title,
    this.description,
    this.fields, {
    super.key,
    this.initial,
    this.action = 'Valider',
    this.hidden = const {},
    this.allowPaste = false,
    this.option,
  });
  final String title;
  final String description;
  final List<String> fields;
  final String? initial;
  final String action;
  final Set<int> hidden;
  final bool allowPaste;
  final Widget? option;
  @override
  State<Prompt> createState() => _PromptState();
}

class _PromptState extends State<Prompt> {
  late final inputs = List.generate(
    widget.fields.length,
    (i) => TextEditingController(text: i == 0 ? widget.initial : null),
  );
  @override
  void dispose() {
    for (final input in inputs) {
      input.dispose();
    }
    super.dispose();
  }

  Future<void> paste(int index) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (mounted && data?.text != null) inputs[index].text = data!.text!.trim();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    scrollable: true,
    insetPadding: const EdgeInsets.all(16),
    actionsOverflowButtonSpacing: 8,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.description),
        if (widget.option case final option?) ...[
          const SizedBox(height: 12),
          option,
        ],
        for (final (i, label) in widget.fields.indexed) ...[
          space,
          TextField(
            controller: inputs[i],
            obscureText: widget.hidden.contains(i),
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: label,
              suffixIcon: widget.allowPaste
                  ? IconButton(
                      tooltip: 'Coller',
                      onPressed: () => paste(i),
                      icon: const Icon(Icons.content_paste_rounded),
                    )
                  : null,
            ),
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, inputs.map((input) => input.text).toList()),
        child: Text(widget.action),
      ),
    ],
  );
}

class PairingQrCode extends StatelessWidget {
  const PairingQrCode(this.code, {super.key, required this.label});

  final String code;
  final String label;

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox.square(
      dimension: (MediaQuery.sizeOf(context).width - 80)
          .clamp(0, 246)
          .toDouble(),
      child: QrImageView(
        data: code,
        errorCorrectionLevel: QrErrorCorrectLevel.M,
        backgroundColor: Colors.white,
        padding: const EdgeInsets.all(24),
        semanticsLabel: label,
      ),
    ),
  );
}

Future<bool?> showCode(
  BuildContext context,
  String code, {
  bool secret = false,
  bool offerRelay = false,
}) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    insetPadding: secret ? const EdgeInsets.all(16) : null,
    title: Text(secret ? 'Code d’association' : 'Message chiffré'),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (secret) ...[
          PairingQrCode(code, label: 'QR code d’association'),
          const Text(
            'Sur le téléphone du parent, choisissez « Associer un téléphone ». Scannez le QR code ou saisissez le code ci-dessous.',
          ),
          space,
          Center(
            child: Text(
              code,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 19,
                color: forest,
              ),
            ),
          ),
          space,
          const Text(
            'Gardez ce code secret. Toute personne qui le connaît peut autoriser des installations.',
            style: TextStyle(color: amber, fontWeight: FontWeight.w600),
          ),
          if (offerRelay) ...[
            space,
            const Text(
              'Le relais familial est inactif. Pour synchroniser ce téléphone après l’association, validez l’adresse du relais.',
            ),
          ],
        ] else ...[
          const Text(
            'Copiez ce message et transmettez-le à l’autre téléphone par votre messagerie habituelle.',
          ),
          space,
          Text(
            code,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontFamily: 'monospace'),
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Fermer'),
      ),
      if (secret && offerRelay)
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Configurer le relais'),
        ),
      if (!secret)
        FilledButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (context.mounted) Navigator.pop(context);
          },
          icon: const Icon(Icons.copy_rounded),
          label: const Text('Copier'),
        ),
    ],
  ),
);
