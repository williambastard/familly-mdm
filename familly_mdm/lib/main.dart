import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'archive_option.dart';
import 'child_messages.dart';
import 'components.dart';
import 'device_access.dart';
import 'factory_reset.dart';
import 'family.dart';
import 'family_dialogs.dart';
import 'family_requests.dart';
import 'kid_art.dart';
import 'pairing.dart';
import 'play_listing.dart';
import 'requests.dart';
import 'screen_share.dart';
import 'screen_time.dart';
import 'updates.dart';

part 'family_home.dart';

void main() {
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/Nunito-OFL.txt');
    yield LicenseEntryWithLineBreaks(['Nunito'], license);
  });
  runApp(const FamilyApp());
}

typedef _ChildSettings = ({RowData time, bool protected});

_ChildSettings? _childSettings(RowData child) {
  // Both edits send the full profile. Never fill gaps from another device or defaults.
  if (child['settings']
      case {'protected': final bool protected, 'time': final RowData time}
      when time['minutes'] is int &&
          time['numbers'] is List &&
          time['level'] is int &&
          time['bonus'] is int &&
          time['repeat'] is bool) {
    return (time: time, protected: protected);
  }
  return null;
}

class FamilyApp extends StatelessWidget {
  const FamilyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Familly MDM',
    theme: familyTheme(),
    debugShowCheckedModeBanner: false,
    home: const FamilyHome(),
  );
}

class FamilyHome extends StatefulWidget {
  const FamilyHome({super.key, this.familyTransport = familyHttp});
  final FamilyTransport familyTransport;
  @override
  State<FamilyHome> createState() => _FamilyHomeState();
}

class _FamilyHomeState extends State<FamilyHome> with WidgetsBindingObserver {
  static const channel = MethodChannel('org.familly.mdm/control');
  RowData? state;
  List<RowData>? apps;
  String? failure;
  // A new EntryForm clears passwords on pause. Keep the role outside that form.
  bool? setupParent;
  bool unlocking = false;
  bool unlockingDevice = false;
  bool busy = false;
  bool syncing = false;
  bool showingNotices = false;
  final presentedNotices = <String>{};
  final pendingChecks = <String>{};
  int tab = 0;
  int epoch = 0;
  Timer? refresh;
  Timer? session;
  static const parentIdle = Duration(seconds: 30);
  bool get parentAutoLock => state?['parentIdleMs'] != -1;
  Duration? lastMove;
  TextEditingController? focusedInput;
  OverlayEntry? privacyCover;
  int activityID = 0;
  Timer? recovery;
  Timer? familyTimer;
  FamilyAccount? family;
  bool familyReading = false;
  bool familyLoaded = false;
  bool familyRefreshing = false;
  FamilyError? familyError;
  void familySetState(VoidCallback change) => setState(change);
  final subscriptions = <String, Timer>{};
  final screenRequests = <String, ScreenRequest>{};
  int get syncSeconds => state?['syncSeconds'] as int? ?? 5;
  bool get ios => state?['ios'] == true;
  bool get parent => state?['parent'] == true;
  bool get parentOnly => state?['parentOnly'] == true;
  String get appName => parentOnly ? 'Familly Parent' : 'Familly MDM';
  bool get admin => state?['admin'] == true;
  bool get owner => !ios && state?['owner'] == true;
  bool get guarded => state?['guarded'] == true;
  bool get managedPlay => !parent && !ios && state?['managedPlay'] == true;
  bool get configured => state?['configured'] == true;
  bool get linked => state?['linked'] == true;
  bool get sharing => !parent && state?['screenSharing'] == true;
  String? get screenInvite {
    final id = state?['screenInvite'];
    if (!childHome || ios || sharing || !online) return null;
    return id is String && id.isNotEmpty ? id : null;
  }

  String get pushStatus {
    final message = state?['pushStatus'];
    if (message is String && message.isNotEmpty) return message;
    return state?['pushEnabled'] == true
        ? 'Synchronisez pour vérifier l’inscription aux notifications.'
        : 'Recevoir une alerte pour chaque nouvelle demande.';
  }

  bool get canCheckUpdates => admin && !ios && state?['managedUpdates'] == true;
  RowData? get time {
    final value = state?['time'] as RowData?;
    return owner && configured && value?.isNotEmpty == true ? value : null;
  }

  bool get timedOut => !admin && time?['locked'] == true;
  bool get online =>
      !timedOut &&
      state?['relay'] == true &&
      (parent ? admin && children.isNotEmpty : linked);
  List<RowData> get children => rows(state?['children']);
  List<RowData> get managedChildren =>
      children.where((d) => d['platform'] != 'ios').toList();
  List<RowData> get requests => rows(state?['requests']);
  List<RowData> get notices => rows(state?['childNotices']);
  bool get childHome => configured && !parent && !admin && !login;
  bool get setupPending => state?['familySetupPending'] == true;
  bool get login =>
      configured && !admin && (parent || unlocking || setupPending);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.pointerRouter.addGlobalRoute(trackPointer);
    HardwareKeyboard.instance.addHandler(trackKeyboard);
    FocusManager.instance.addListener(trackFocus);
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (call.method == 'requestsChanged') {
        await load();
        return;
      }
      if (call.method == 'openRequests') {
        if (parent && admin) {
          setState(() => tab = 0);
          if (online) await execute('sync');
        }
        return;
      }
      if (call.method != 'timeChanged' || state == null) return;
      final before = timedOut;
      setState(() {
        state = {...state!, 'time': call.arguments};
        if (timedOut && !before) unlocking = false;
      });
      // The inbox is also available on the locked screen. Keep a message
      // readable if the daily allowance runs out while it is open.
      if (timedOut && !before && !showingNotices) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    });
    load();
    familyTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (admin &&
          family != null &&
          !busy &&
          ModalRoute.isCurrentOf(context) == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(refreshFamily());
      }
    });
    // Reconcile unsent local changes even if the remote mailbox never changes.
    recovery = Timer.periodic(const Duration(minutes: 1), (_) {
      if (online &&
          !busy &&
          ModalRoute.isCurrentOf(context) == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        execute('sync');
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WidgetsBinding.instance.pointerRouter.removeGlobalRoute(trackPointer);
    HardwareKeyboard.instance.removeHandler(trackKeyboard);
    FocusManager.instance.removeListener(trackFocus);
    focusedInput?.removeListener(parentInput);
    removeCover();
    channel.setMethodCallHandler(null);
    refresh?.cancel();
    session?.cancel();
    recovery?.cancel();
    familyTimer?.cancel();
    stopSubscriptions();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState status) {
    if (status != AppLifecycleState.resumed) stopSubscriptions();
    if (status == AppLifecycleState.paused ||
        status == AppLifecycleState.hidden) {
      if (admin && parent) {
        if (privacyCover != null) return;
        // Keep the route stack and scroll positions, but never show an old
        // frame until the native clock has checked the session on resume.
        final cover = OverlayEntry(
          builder: (_) => const ModalBarrier(color: forest, dismissible: false),
        );
        privacyCover = cover;
        Navigator.of(context).overlay!.insert(cover);
      } else if (!unlockingDevice) {
        conceal();
      }
    } else if (status == AppLifecycleState.resumed) {
      if (privacyCover != null) {
        unawaited(resumeParent());
      } else if (!unlockingDevice) {
        unawaited(load());
      }
    }
  }

  void removeCover() {
    privacyCover?.remove();
    privacyCover?.dispose();
    privacyCover = null;
  }

  Future<void> resumeParent() async {
    final started = epoch;
    if (state?['parentIdleMs'] is int) {
      await checkParentSession(activity: false);
    } else {
      await load();
    }
    if (!active(started) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    removeCover();
    listenForRequests();
    if (state?['parentIdleMs'] is int) unawaited(load());
  }

  // Pointer routes also see dialogs and scanner screens above FamilyHome.
  void trackPointer(PointerEvent event) {
    // Sample long drags without sending a platform message on every frame.
    // Always count the final release, even on a short swipe.
    if (event is PointerMoveEvent || event is PointerPanZoomUpdateEvent) {
      final previous = lastMove;
      if (previous != null &&
          event.timeStamp - previous < const Duration(milliseconds: 200)) {
        return;
      }
      lastMove = event.timeStamp;
    }
    if (event is PointerDownEvent ||
        event is PointerMoveEvent ||
        event is PointerUpEvent ||
        event is PointerSignalEvent ||
        event is PointerPanZoomUpdateEvent ||
        event is PointerPanZoomEndEvent) {
      parentInput();
    }
  }

  bool trackKeyboard(KeyEvent event) {
    if (event is! KeyUpEvent) parentInput();
    return false;
  }

  void trackFocus() {
    focusedInput?.removeListener(parentInput);
    focusedInput = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<EditableText>()
        ?.controller;
    focusedInput?.addListener(parentInput);
  }

  void armSession(Duration duration) {
    session?.cancel();
    session = Timer(duration, lock);
  }

  void parentInput() {
    if (!mounted ||
        !admin ||
        !parent ||
        !parentAutoLock ||
        privacyCover != null ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    armSession(parentIdle);
    if (state?['parentIdleMs'] is int) {
      unawaited(checkParentSession(activity: true));
    }
  }

  Future<void> checkParentSession({required bool activity}) async {
    final started = epoch;
    final id = ++activityID;
    int? remaining;
    try {
      remaining = await channel.invokeMethod<int>(
        activity ? 'parentActivity' : 'parentRemaining',
      );
    } on PlatformException {
      // If the system cannot confirm the session, keep the account locked.
    }
    if (!active(started) || !admin || !parent || id != activityID) return;
    if (remaining == -1) {
      session?.cancel();
      session = null;
    } else if (remaining == null || remaining <= 0) {
      await lock();
    } else if (!activity || remaining < parentIdle.inMilliseconds) {
      armSession(Duration(milliseconds: remaining));
    }
  }

  void conceal() {
    if (!mounted) return;
    epoch++;
    presentedNotices.clear();
    removeCover();
    syncing = false;
    family = null;
    familyLoaded = false;
    familyRefreshing = false;
    familyReading = false;
    familyError = null;
    stopSubscriptions();
    session?.cancel();
    session = null;
    refresh?.cancel();
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (admin) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..removeCurrentSnackBar();
    }
    setState(() {
      if (admin) failure = null;
      if (state != null) {
        state = {
          ...state!,
          'admin': false,
          'server': '',
          'pushEnabled': false,
          'pushStatus': '',
          'cleanup': '',
          'catalog': const {},
          'appUpdate': const {},
          'children': [],
          if (parent) 'requests': [],
        };
      }
      apps = null;
      tab = 0;
      unlocking = false;
    });
  }

  void stopSubscriptions() {
    for (final timer in subscriptions.values) {
      timer.cancel();
    }
    subscriptions.clear();
  }

  // Managed Android children listen in their service, even in lock task mode.
  // Parent reads run concurrently, but only one sync can change the inbox at a time.
  void listenForRequests() {
    if (!mounted ||
        (!parent && !ios) ||
        !online ||
        state?['syncSeconds'] == null ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      stopSubscriptions();
      return;
    }
    final active = parent
        ? children.map((item) => item['channel']).whereType<String>().toSet()
        : {'local'};
    for (final id in subscriptions.keys.toSet().difference(active)) {
      subscriptions.remove(id)?.cancel();
    }
    if (busy) return;
    for (final id in active.difference(subscriptions.keys.toSet())) {
      scheduleSubscription(id, Duration.zero);
    }
  }

  void scheduleSubscription(String id, Duration delay, {Duration? afterSync}) {
    late final Timer timer;
    bool current() =>
        mounted &&
        subscriptions[id] == timer &&
        online &&
        (parent || ios) &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    timer = Timer(delay, () async {
      if (!current()) return;
      final retry = Duration(seconds: syncSeconds);
      var next = afterSync ?? const Duration(milliseconds: 100);
      if (afterSync == null) {
        bool? changed;
        try {
          changed = await channel.invokeMethod<bool>('subscribe', {
            'channel': id,
          });
        } on PlatformException {
          // A proxy can drop the long poll while ordinary mailbox reads still work.
          changed = null;
        }
        if (!mounted || !current()) return;
        if (changed == false) {
          scheduleSubscription(id, next);
          return;
        }
        if (changed == null) next = retry;
      }
      // Queue the read even when several phones fall back to polling together.
      if (busy || syncing || ModalRoute.isCurrentOf(context) != true) {
        scheduleSubscription(
          id,
          const Duration(milliseconds: 250),
          afterSync: next,
        );
        return;
      }
      try {
        if (parent) {
          await syncParent({'channel': id}, subscription: true);
        } else {
          await syncChannel(id, current);
        }
      } on PlatformException {
        // A failed sync does not advance the tag. Retry without repeated snackbars.
        next = retry;
      }
      if (current()) scheduleSubscription(id, next);
    });
    subscriptions[id] = timer;
  }

  // A mailbox read must not disable navigation or shift the current page.
  Future<void> syncParent(
    Map<String, Object?>? args, {
    bool subscription = false,
    bool manual = false,
  }) async {
    if (syncing || !admin || !parent) return;
    final started = epoch;
    syncing = true;
    try {
      await channel.invokeMethod<void>('sync', args);
      if (active(started) && !subscription && family != null) {
        await refreshFamily();
      }
    } on PlatformException catch (e) {
      if (subscription) rethrow;
      if (manual && active(started)) {
        notify(e.message ?? 'Synchronisation impossible.');
      }
    } finally {
      if (active(started)) await load();
      if (active(started)) syncing = false;
    }
  }

  Future<void> syncChannel(
    String id,
    bool Function() current, {
    bool settingsOnly = false,
  }) async {
    setState(() => busy = true);
    try {
      await channel.invokeMethod<void>('sync', {
        'channel': id,
        if (settingsOnly && ios) 'settingsOnly': true,
      });
    } finally {
      if (current()) await load();
      if (mounted) {
        setState(() => busy = false);
        listenForRequests();
      }
    }
  }

  Future<void> lock() async {
    conceal();
    await channel.invokeMethod<void>('lock');
    if (!parent) await load();
  }

  Future<void> load() async {
    final started = epoch;
    try {
      final result = await channel.invokeMapMethod<Object?, Object?>('state');
      if (!mounted || epoch != started || result == null) return;
      if (result['storageError'] == true) {
        conceal();
        setState(
          () => failure = 'Impossible d’ouvrir les données de cet iPhone. Déverrouillez-le et réessayez.',
        );
        return;
      }
      if (admin && result['admin'] != true) conceal();
      final opening = !admin || parent != (result['parent'] == true);
      final policyChanged = parentAutoLock != (result['parentIdleMs'] != -1);
      // Compose the first unlocked frame with the local family already present.
      // Waiting for the network here would make offline access impossible.
      final readLocalFamily =
          result['admin'] == true &&
          result['familySupported'] == true &&
          !familyLoaded;
      if (readLocalFamily) {
        if (familyReading) return;
        await readFamily(started, asParent: result['parent'] == true);
        if (!active(started)) return;
      }
      setState(() {
        if (parent != (result['parent'] == true)) tab = 0;
        state = result;
        failure = null;
        if (configured || owner) setupParent = null;
        if (admin) unlocking = false;
      });
      if (admin && (opening || policyChanged || session == null)) {
        if (policyChanged) activityID++;
        if (parent && !parentAutoLock) {
          session?.cancel();
          session = null;
        } else if (parent) {
          final ms = result['parentIdleMs'] as int?;
          armSession(Duration(milliseconds: ms ?? parentIdle.inMilliseconds));
        } else {
          armSession(const Duration(minutes: 2));
        }
      }
      if (readLocalFamily && family != null) unawaited(refreshFamily());
      if (!mounted || epoch != started) return;
      listenForRequests();
      refresh?.cancel();
      if ((sharing || screenInvite != null) &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        refresh = Timer(const Duration(seconds: 1), load);
      } else if (requests.any((r) => requestStatus(r) == 'installing')) {
        refresh = Timer(const Duration(seconds: 2), load);
      }
    } on MissingPluginException {
      if (mounted && started == epoch) {
        setState(() => failure = 'Familly MDM nécessite Android ou iOS.');
      }
    } on PlatformException catch (e) {
      if (mounted && started == epoch) {
        setState(() => failure = e.message ?? 'Chargement impossible.');
      }
    }
  }

  void notify(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> execute(String method, [Map<String, Object?>? args]) async {
    if (busy) return;
    final started = epoch;
    if (method == 'sync' && admin && parent) {
      await syncParent(args, manual: true);
      return;
    }
    // Both Android choosers may temporarily cover the activity.
    bool current() =>
        mounted &&
        (started == epoch || method == 'pick' || method == 'startScreenShare');
    setState(() {
      busy = true;
      unlockingDevice = method == 'unlockDevice';
    });
    String? code;
    String? error;
    var loaded = false;
    try {
      final result = await channel.invokeMethod<Object?>(method, args);
      if (!current()) return;
      if (method == 'relay' || method == 'setSyncSeconds') stopSubscriptions();
      if (method == 'change' && (!parent || parentAutoLock)) {
        armSession(parent ? parentIdle : const Duration(minutes: 2));
      }
      if (method == 'unlockDevice' && result != true) return;
      if (method == 'apps' || method == 'suspend') {
        final items = method == 'apps'
            ? result
            : await channel.invokeMethod<Object?>('apps');
        if (mounted && started == epoch) setState(() => apps = rows(items));
      }
      if (method == 'pairCode' ||
          method == 'request' ||
          method == 'respond' && !online) {
        code = result as String?;
      }
      if (method == 'managedPlayBinding' &&
          mounted &&
          admin &&
          managedPlay &&
          !sharing) {
        final binding = result as RowData;
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: const Text('Association Managed Google Play'),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Canal'),
                SelectableText(binding['channel'] as String),
                space,
                const Text('Clé du relais (approvalKey)'),
                SelectableText(binding['approvalKey'] as String),
                space,
                const Text(
                  'Cette clé permet d’autoriser des installations. Réservez-la au fichier privé du relais de votre organisation.',
                  style: TextStyle(color: amber),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Fermer'),
              ),
            ],
          ),
        );
      }
      if (method == 'sync' && family != null) await refreshFamily();
      if (method == 'managedPlayStatus') {
        notify(switch (result) {
          'queued' => 'Accord reçu. Envoi à Google en cours.',
          'applied' => 'Google a accepté la règle. L’appareil de l’enfant confirmera l’installation.',
          'failed' => 'Échec de l’envoi à Google. Contactez l’administrateur avant une nouvelle demande.',
          _ =>
            'État indisponible ou expiré. Vérifiez le téléphone de l’enfant.',
        });
      }
      if (method == 'remove' && !parent && family != null) {
        await _saveFamily(null, started, first: true);
      }
      if (method == 'change') notify('Mot de passe modifié.');
      if (method == 'startScreenShare' && result == false) {
        notify('Partage annulé.');
      }
      if (method == 'setTime') notify('Temps d’écran enregistré.');
      if (method == 'uninstallChildApp') {
        notify('Commande de désinstallation envoyée.');
      }
      if (method == 'restoreAccess') notify(result as String);
      if (method == 'factoryReset') {
        notify('Réinitialisation demandée à Android.');
      }
      if (method == 'factoryResetChild') {
        notify(
          'Commande transmise au relais pour « ${args?['name']} ». '
          'L’effacement n’est pas confirmé.',
        );
      }
      if (method == 'setChildAccess') {
        notify(
          args?['blocked'] == true
              ? 'Commande envoyée. Blocage automatique dès réception.'
              : 'Commande envoyée. Déblocage automatique dès réception.',
        );
      }
      if (method == 'answerExercise') notify(result as String);
      if (method == 'requestPlay' && result == 'preparing') return;
      if (method == 'pick' && result == 'updating') {
        notify('Mise à jour lancée. Le résultat apparaîtra dans l’historique.');
      }
      if (method == 'requestPlay' && result == 'supervisionReady') {
        notify('La supervision Google est déjà disponible sur ce téléphone.');
        return;
      }
      if (method == 'requestPlay' && result == 'supervisionApproved') {
        notify(
          'Family Link est autorisé. Un parent peut terminer le téléchargement dans l’historique.',
        );
        return;
      }
      if (method == 'requestPlay' && result == 'alreadyUpdatable') {
        notify(
          'Cette application est déjà installée. Google Play peut la mettre à jour pendant la charge, écran éteint.',
        );
        return;
      }
      if (method == 'requestAppStore' ||
          method == 'requestPlay' ||
          method == 'pick' && result == true) {
        notify('Demande enregistrée sur ce téléphone.');
      }
      if ([
            'unlock',
            'unlockDevice',
            'relay',
            'addChild',
            'requestPlay',
            'requestAppStore',
            'autoUpdates',
            'protection',
            'setTime',
            'suspend',
            'setChildApp',
            'uninstallChildApp',
            'setChildSettings',
          ].contains(method) ||
          method == 'pick' && result == true) {
        await load();
        loaded = true;
        if (current() && online) {
          if (parent) {
            unawaited(syncParent(null));
          } else {
            loaded = false;
            await channel.invokeMethod<void>('sync');
          }
        }
      }
    } on PlatformException catch (e) {
      if (current()) error = e.message ?? 'Opération impossible.';
    } finally {
      if (current() && !loaded) await load();
      if (mounted) {
        setState(() {
          busy = false;
          unlockingDevice = false;
        });
        listenForRequests();
      }
    }
    if (!mounted || !current()) return;
    if (error != null) notify(error);
    if (error == null &&
        method == 'create' &&
        args?['parent'] != true &&
        owner) {
      // Ask before opening Android's confirmation screen for the Play monitor.
      await configurePlayClicks(true);
      if (!mounted || !current()) return;
    }
    if (code != null &&
        !timedOut &&
        started == epoch &&
        (method == 'request' || admin)) {
      final setupRelay = await showCode(
        context,
        code,
        secret: method == 'pairCode',
        offerRelay: state?['relay'] == false,
      );
      if (setupRelay == true && current() && admin) await configureRelay();
    }
  }

  Future<void> checkUpdates(String method) async {
    if (!admin || busy || pendingChecks.contains(method)) return;
    final started = epoch;
    setState(() => pendingChecks.add(method));
    try {
      final message = await channel.invokeMethod<String>(method);
      if (!mounted || !admin) return;
      // A reopened parent session can read the latest status, never the previous session's message.
      if (epoch == started && message != null) notify(message);
      await load();
    } on PlatformException catch (e) {
      if (mounted && epoch == started && admin) {
        notify(e.message ?? 'Vérification impossible.');
      }
    } finally {
      if (mounted) setState(() => pendingChecks.remove(method));
    }
  }

  Future<void> connectGoogleChild() async {
    if (!admin || !owner || busy) return;
    final started = epoch;
    final step = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Compte Google enfant'),
        scrollable: true,
        insetPadding: const EdgeInsets.all(16),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Pendant 5 minutes maximum, les boutiques pourront installer des applications. '
              'Gardez le téléphone en main. Revenez dans Familly ou éteignez l’écran pour terminer.',
            ),
            space,
            const Text(
              'Compte déjà saisi',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const Text(
              'Si « Suivant » reste bloqué, vérifiez les services Google Play, puis reprenez la supervision. '
              'Si les paramètres s’ouvrent, choisissez Google → Tous les services → Contrôle parental.',
            ),
            space,
            FilledButton(
              onPressed: () => Navigator.pop(dialog, 'resume'),
              child: const Text(
                'Reprendre la supervision',
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => Navigator.pop(dialog, 'updateServices'),
              child: const Text(
                'Vérifier les services Google Play',
                textAlign: TextAlign.center,
              ),
            ),
            const Divider(height: 32),
            const Text(
              'Ajouter un compte',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => Navigator.pop(dialog, 'add'),
              child: const Text(
                'Continuer avec Google',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Annuler'),
          ),
        ],
      ),
    );
    if (step != null && mounted && admin && owner && started == epoch) {
      await execute(
        'connectGoogleChild',
        step == 'add' ? null : {'step': step},
      );
    }
  }

  Future<void> openAndroidSettings() async {
    final started = epoch;
    final choice = await prompt(
      const Prompt(
        'Ouvrir les paramètres Android ?',
        'Vous n’avez rien à confirmer dans Android. Recherchez le réglage à modifier, '
            'par exemple « Wi-Fi » pour choisir un réseau.\n\n'
            'Gardez le téléphone en main. Le compteur de l’enfant reste en pause '
            'pendant 5 min maximum. Revenez dans Familly ou éteignez l’écran pour terminer.',
        [],
        action: 'Ouvrir les paramètres',
      ),
    );
    if (choice != null &&
        mounted &&
        started == epoch &&
        admin &&
        !parent &&
        time != null) {
      await execute('configureDevice');
    }
  }

  Future<void> configureTime() async {
    final values = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) => TimeSettings(time!),
    );
    if (values != null && mounted && admin) await execute('setTime', values);
  }

  Future<void> phone(String method, [String? number]) async {
    try {
      await channel.invokeMethod<void>(
        method,
        number == null ? null : {'number': number},
      );
    } on PlatformException catch (e) {
      notify(e.message ?? 'Appel indisponible.');
    }
  }

  Future<List<String>?> prompt(Prompt content) =>
      showDialog<List<String>>(context: context, builder: (context) => content);

  List<String> approvalPeers(List<RowData> batch) {
    final current = roster;
    if (!parent || !online || current == null) return [];
    return additionalApprovalChannels(
      batch,
      current.assignments,
      current.platforms,
    );
  }

  Future<void> decide(List<RowData> batch, bool approve) async {
    final item = batch.first;
    final peers = approve ? approvalPeers(batch) : <String>[];
    final targets = [
      for (final request in batch) request['child'],
      for (final peer in peers) roster!.names[peer],
    ];
    final grouped = targets.length > 1;
    final started = epoch;
    final version = roster?.version;
    final devices = grouped
        ? "${roster?.childOf(item['channel'] as String)} · ${targets.length} appareils\n${targets.join(' · ')}\n\n"
        : '';

    final play = item['source'] == 'play';
    final appStore = item['source'] == 'appstore';
    final managedChannels = {
      for (final device in children)
        if (device['managedPlay'] == true) device['channel'] as String,
    };
    final managedPeers = peers.where(managedChannels.contains).toSet();
    final managed =
        batch.where(managedPlayRequest).length + managedPeers.length;
    final sourceChannel = item['channel'] as String?;
    final eligible =
        approve &&
        parent &&
        online &&
        sourceChannel != null &&
        !appStore &&
        managed == 0 &&
        // A pending request may predate the device's Managed Play enrollment.
        !batch.any((r) => managedChannels.contains(r['channel'])) &&
        archiveRequest(item) &&
        item['platform'] != 'ios';
    final others = <String, String>{
      if (eligible)
        for (final device in children)
          if (device['platform'] == 'android' &&
              device['managedPlay'] != true &&
              !batch.any((r) => r['channel'] == device['channel']) &&
              !peers.contains(device['channel']))
            device['channel'] as String: device['name'] as String,
    };
    var archive = false;
    final choice = await prompt(
      Prompt(
        !approve
            ? 'Refuser la demande ?'
            : play || appStore
            ? 'Autoriser cette application ?'
            : 'Autoriser cette version ?',
        devices +
            (managed > 0 && approve
                ? "${item['packageName']}\n\nLe relais transmettra l’identifiant de l’application à Google. Sur les appareils inscrits, Managed Google Play téléchargera et installera l’application automatiquement. Aucun APK ne transitera par le relais. L’enfant ne pourra pas désinstaller l’application tant que la règle restera active."
                      "${managed < targets.length ? '\n\nSur les autres appareils, l’enfant pourra ouvrir la fiche et toucher « Installer » dans Google Play.' : ''}"
                : apkComboRequest(item) && approve
                ? "${item['label']}  ·  ${item['version']}\n${item['packageName']}\n\nCe fichier a été sélectionné après ouverture d’APKCombo, un site tiers. Vérifiez l’empreinte du certificat auprès de l’éditeur. Votre accord lance l’installation de ce fichier sur le téléphone.\n\nCertificat SHA-256\n${item['signerSha256']}"
                : fdroidRequest(item) && approve
                ? "${item['label']}  ·  ${item['version']}\n${item['packageName']}\n\nL’appareil a vérifié et préparé l’APK de F-Droid. Cette version peut différer de celle de Google Play. Votre accord lance automatiquement l’installation de ce fichier."
                : appStore
                ? "${item['label']} · App Store ${item['packageName']}\n\n"
                      "${approve ? 'L’enfant recevra votre accord et pourra ouvrir la fiche dans l’App Store. Le téléchargement reste manuel.' : 'La demande sera clôturée sans installation.'}"
                : play
                ? "${item['label']}\n${item['packageName']}\n\n"
                      "${approve ? 'Si un téléchargement est nécessaire, Familly ouvrira la fiche sur l’appareil de l’enfant. Il lui restera à toucher « Installer ». Android autorise temporairement les installations depuis les boutiques pendant cinq minutes maximum. Familly tente de suspendre les autres nouvelles applications.' : 'La demande sera clôturée sans installation.'}"
                : '${item['label']}  ·  ${item['version']}\n${item['packageName']}\n\n'
                      '${approve ? 'Le téléphone géré lancera automatiquement l’installation dès réception de votre accord. Vérifiez la source de l’APK avant de confirmer.' : 'Cette demande sera clôturée sans installation.'}'),
        const [],
        option: eligible
            ? ArchiveOption(
                onChanged: (enabled) => archive = enabled,
                devices: [
                  for (final target in targets) target.toString(),
                  ...others.values,
                ],
              )
            : null,
        action: grouped && others.isEmpty
            ? "${approve ? 'Autoriser' : 'Refuser'} sur ${targets.length} appareils"
            : approve
            ? 'Autoriser'
            : 'Refuser',
      ),
    );
    if (choice == null || !active(started) || !admin || busy) return;
    String? archiveKey;
    if (archive && eligible) {
      // Play and independently signed APKs can use the same package name.
      final origin = play ? 'play' : "apk/${item['signerSha256']}";
      final scope = "$origin/${item['packageName']}";
      try {
        final account = family;
        if (account?.roster != null) {
          archiveKey = await _api(account!).archiveKey(account, scope);
        } else {
          final paired = await _familyDevices();
          archiveKey = pairedArchiveKey(
            paired.singleWhere((d) => d['channel'] == sourceChannel),
            scope,
          );
        }
      } catch (_) {
        if (active(started)) {
          notify('Vérifiez l’association avant de partager une sauvegarde.');
        }
        return;
      }
      if (!active(started) || !admin || busy || roster?.version != version) {
        return;
      }
    }
    final recipients = <String>{
      ...peers,
      if (archiveKey != null) ...others.keys,
    };
    final direct = [...batch];
    final failed = <String>[];
    if (archiveKey != null) {
      for (final peer in recipients.toList()) {
        final pending = requests
            .where(
              (candidate) =>
                  candidate['channel'] == peer &&
                  requestStatus(candidate) == 'pending' &&
                  candidate['packageName'] == item['packageName'],
            )
            .toList();
        if (pending.isEmpty) continue;
        recipients.remove(peer);
        if (pending.length == 1 &&
            archiveRequest(item, matching: pending.single)) {
          direct.add(pending.single);
        } else {
          failed.add(others[peer] ?? roster?.names[peer] ?? 'Appareil');
        }
      }
    }
    if (grouped ||
        recipients.isNotEmpty ||
        direct.length > 1 ||
        failed.isNotEmpty) {
      setState(() => busy = true);
      try {
        await refreshFamily();
        if (!active(started) || !admin) return;
        if (familyError != null ||
            familyRefreshing ||
            roster?.version != version) {
          notify(
            'Vérifiez la composition du groupe et réessayez après synchronisation.',
          );
          return;
        }
        RowData? approved;
        for (final request in direct) {
          if (!active(started) || !admin) return;
          try {
            await channel.invokeMethod<Object?>('respond', {
              'channel': request['channel'],
              'id': request['id'],
              'approve': approve,
              'archiveKey': ?archiveKey,
            });
            if (approve) approved ??= request;
          } on PlatformException {
            failed.add(request['child'].toString());
          }
        }
        // Never propagate an unconfirmed decision (e.g. another parent refused).
        for (final peer in recipients) {
          if (!active(started) || !admin) return;
          try {
            if (approved != null) {
              await channel.invokeMethod<void>('shareApproval', {
                'channel': peer,
                'from': approved['channel'],
                'id': approved['id'],
                'managed': managedPeers.contains(peer),
                'archiveKey': ?archiveKey,
              });
              continue;
            }
          } on PlatformException {
            // Report the affected device and continue with the other peers.
          }
          failed.add(others[peer] ?? roster?.names[peer] ?? 'Appareil');
        }
        if (active(started)) {
          notify(
            failed.isEmpty
                ? 'Décision envoyée aux ${direct.length + recipients.length} appareils.'
                : 'Décision à vérifier pour ${failed.join(', ')}.',
          );
        }
      } finally {
        if (active(started)) await load();
        if (mounted) {
          setState(() => busy = false);
          listenForRequests();
        }
      }
    } else {
      await execute(parent ? 'respond' : 'decide', {
        'id': item['id'],
        'approve': approve,
        if (parent) 'channel': item['channel'],
        'archiveKey': ?archiveKey,
      });
    }
  }

  Future<void> importMessage() async {
    final values = await prompt(
      Prompt(
        parent ? 'Recevoir une demande' : 'Recevoir une réponse',
        parent
            ? 'Collez le message chiffré envoyé par l’enfant.'
            : ios
            ? 'Colle la réponse chiffrée du parent.'
            : 'Collez la réponse du parent. Un APK approuvé s’installe dès réception sur un téléphone géré.',
        const ['Message chiffré'],
        allowPaste: true,
        action: 'Importer',
      ),
    );
    if (values != null) {
      await execute(parent ? 'import' : 'applyAnswer', {'token': values.first});
    }
  }

  Future<void> remove(String channel) async {
    final current = family;
    if (current != null &&
        current.roster?.devices.containsKey(channel) == true) {
      final choice = await prompt(
        const Prompt(
          'Retirer cet appareil de la famille ?',
          'Chaque parent perdra cette association et son historique local lors de la synchronisation. Révoquez aussi le code depuis l’appareil enfant.',
          [],
          action: 'Retirer',
        ),
      );
      if (choice != null) {
        await editFamily(current, (r) => r.removeDevice(channel));
      }
      return;
    }
    final values = await prompt(
      Prompt(
        'Supprimer l’association ?',
        parent
            ? 'Les demandes de cet enfant seront effacées ici. Pour révoquer le code, supprimez-le aussi sur le téléphone de l’enfant.'
            : 'Le code actuel et toutes les réponses associées ne seront plus acceptés. Les demandes locales seront conservées.',
        const [],
        action: 'Supprimer',
      ),
    );
    if (values == null || !mounted || !admin) return;
    if (familyRefreshing || current != family) {
      notify(
        'La famille est en cours de synchronisation. Réessayez dans un instant.',
      );
      return;
    }
    await execute('remove', {'channel': channel});
  }

  Future<void> uninstallChildApp(RowData child, RowData app) async {
    final values = await prompt(
      Prompt(
        'Désinstaller cette application à distance ?',
        '${child['name']}\n\n${app['label']}\n${app['packageName']}\n\n'
            'À sa prochaine synchronisation, cet appareil supprimera l’application et ses données. '
            'La sauvegarde partagée sera effacée. L’application restera installée sur les autres appareils. '
            'Toute réinstallation nécessitera un nouvel accord.',
        const [],
        action: 'Désinstaller',
      ),
    );
    if (values == null || !admin) return;
    await execute('uninstallChildApp', {
      'channel': child['channel'],
      'packageName': app['packageName'],
    });
  }

  bool canResetChild(RowData child) =>
      parent &&
      child['platform'] == 'android' &&
      child['managedPlay'] != true &&
      child['canFactoryReset'] == true;

  Future<void> factoryReset([RowData? child]) async {
    if (!admin || busy) return;
    final started = epoch;
    final id = child?['channel'] as String?;
    final name = child?['name'] as String?;
    bool eligible() {
      if (child == null) {
        return !parent && owner && state?['canFactoryReset'] == true;
      }
      return id != null &&
          name != null &&
          children.any(
            (d) => d['channel'] == id && d['name'] == name && canResetChild(d),
          );
    }

    if (!eligible()) return;
    if (child != null && !online) {
      notify('Configurez le relais familial sur les deux appareils.');
      return;
    }
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => FactoryResetDialog(deviceName: name),
    );
    if (values == null || !active(started) || !admin || busy) return;
    if (!eligible() || child != null && !online) {
      notify('Appareil indisponible. Vérifiez la synchronisation.');
      return;
    }
    if (child == null) {
      await execute('factoryReset', values);
    } else {
      await execute('factoryResetChild', {
        ...values,
        'channel': id,
        'name': name,
      });
    }
  }

  Future<void> manageAccess(bool blocked, {String? device}) async {
    if (!parent || !admin || busy || children.isEmpty) return;
    if (!online) {
      notify(
        'Configurez le relais familial dans Réglages sur les deux appareils.',
      );
      return;
    }
    final started = epoch;
    final targets = device != null
        ? [device]
        : await showDialog<List<String>>(
            context: context,
            builder: (_) => DevicePicker(
              devices: blocked
                  ? managedChildren
                  : managedChildren
                        .where((d) => d['accessBlocked'] == true)
                        .toList(),
              title: blocked ? 'Bloquer l’accès' : 'Rétablir l’accès',
              description: blocked
                  ? 'Les téléphones seront bloqués dès réception. Les appels autorisés et d’urgence restent disponibles.'
                  : 'Le temps d’écran restant et les limites habituelles s’appliqueront dès réception.',
              action: blocked ? 'Bloquer' : 'Rétablir',
            ),
          );
    if (targets == null ||
        targets.isEmpty ||
        !mounted ||
        started != epoch ||
        !parent ||
        !admin ||
        !online ||
        !managedChildren
            .map((child) => child['channel'])
            .toSet()
            .containsAll(targets)) {
      return;
    }
    await execute('setChildAccess', {'channels': targets, 'blocked': blocked});
  }

  Future<_ChildSettings?> loadChildSettings(RowData child) async {
    if (!parent || !admin || busy) return null;
    if (!online) {
      notify(
        'Configurez le relais familial dans Réglages sur les deux appareils.',
      );
      return null;
    }
    final id = child['channel'] as String;
    final started = epoch;
    bool current() => mounted && started == epoch && parent && admin && online;
    while (current() && !busy) {
      final device = children.where((d) => d['channel'] == id).firstOrNull;
      if (device == null) return null;
      final cached = _childSettings(device);
      if (cached != null) return cached;
      try {
        await syncChannel(id, current, settingsOnly: true);
      } on PlatformException catch (error) {
        if (current()) notify(error.message ?? 'Synchronisation impossible.');
        return null;
      }
      if (!current() || failure != null) return null;
      final updated = children.where((d) => d['channel'] == id).firstOrNull;
      if (updated == null) return null;
      final settings = _childSettings(updated);
      if (settings != null) return settings;
      final server = state?['server'];
      final address = server is String && server.isNotEmpty
          ? 'Validez l’adresse $server.'
          : 'Validez la même adresse que sur ce téléphone.';
      final retry = await prompt(
        Prompt(
          'Réglages indisponibles pour ${updated['name']}',
          'Sur l’Android de l’enfant, ouvrez Espace parent → Réglages → Relais familial. '
              '$address Dans Demandes, touchez « Synchroniser maintenant ».\n\n'
              'Le temps d’écran et le contrôle des installations sont indisponibles en mode limité.',
          const [],
          action: 'Réessayer',
        ),
      );
      if (retry == null) return null;
    }
    return null;
  }

  Future<void> manageChildTime(RowData child) async {
    final started = epoch;
    final settings = await loadChildSettings(child);
    if (settings == null || !mounted || started != epoch || !admin) return;
    final values = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) => TimeSettings(settings.time),
    );
    if (values == null || !mounted || started != epoch || !admin) return;
    final targets = await showDialog<List<String>>(
      context: context,
      builder: (_) => DevicePicker(
        devices: managedChildren,
        title: 'Appliquer à quels téléphones ?',
        action: 'Appliquer',
        initialChannel: child['channel'] as String,
      ),
    );
    if (targets == null || !mounted || started != epoch || !admin) return;
    final copyProtection = settings.protected;
    final disablesAny =
        !copyProtection &&
        children.any(
          (device) =>
              targets.contains(device['channel']) &&
              _childSettings(device)?.protected != false,
        );
    if (disablesAny &&
        await prompt(
              const Prompt(
                'Désactiver la protection sur plusieurs téléphones ?',
                'Les boutiques et les installations directes seront accessibles sans accord sur chaque téléphone sélectionné.',
                [],
                action: 'Continuer',
              ),
            ) ==
            null) {
      return;
    }
    if (!mounted || started != epoch || !admin || !online) return;
    await execute('setChildSettings', {
      'channels': targets,
      'settings': {...values, 'protected': copyProtection},
    });
  }

  Future<void> setChildProtection(RowData child, [bool? requested]) async {
    final started = epoch;
    final settings = await loadChildSettings(child);
    if (settings == null || !mounted || started != epoch || !admin) return;
    final active = requested ?? !settings.protected;
    if (active == settings.protected) return;
    if (!active || requested == null) {
      final confirmation = await prompt(
        Prompt(
          active ? 'Activer la protection ?' : 'Désactiver la protection ?',
          active
              ? 'Les installations sur ce téléphone nécessiteront l’accord d’un parent.'
              : 'Les boutiques et les installations directes seront accessibles sans accord sur ce téléphone.',
          const [],
          action: active ? 'Activer' : 'Désactiver',
        ),
      );
      if (confirmation == null ||
          !mounted ||
          started != epoch ||
          !admin ||
          !online) {
        return;
      }
    }
    final time = settings.time;
    await execute('setChildSettings', {
      'channels': [child['channel']],
      'settings': {
        'minutes': time['minutes'],
        'numbers': time['numbers'],
        'level': time['level'],
        'bonus': time['bonus'],
        'repeat': time['repeat'],
        'protected': active,
      },
    });
  }

  // On iOS the scanner requests access when the preview opens.
  Future<bool> Function()? get requestCamera => ios
      ? null
      : () async =>
            await channel.invokeMethod<bool>('requestPairCamera') == true;

  Future<void> addChild() async {
    final started = epoch;
    final values = await showDialog<({String name, String code})>(
      context: context,
      builder: (_) => PairChildDialog(requestCamera: requestCamera),
    );
    if (values != null && mounted && admin && started == epoch) {
      await execute('addChild', {'name': values.name, 'code': values.code});
      if (mounted && parent && !ios) await push(true);
    }
  }

  Future<void> configureRelay() async {
    final started = epoch;
    final values = await prompt(
      Prompt(
        'Relais familial',
        'Validez la même adresse sur les deux appareils pour synchroniser les demandes et les réglages. L’association fournit automatiquement les identifiants du relais.',
        const ['Adresse HTTPS'],
        initial: state?['relay'] == true
            ? (state!['server'] as String)
            : 'https://mdm.corevault.fr',
      ),
    );
    if (values != null && mounted && admin && started == epoch) {
      await execute('relay', {'server': values[0], 'token': ''});
    }
  }

  Future<void> configureSync() async {
    final started = epoch;
    final seconds = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Vérification du relais'),
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Text(
              'Les changements arrivent dès leur publication. Ce délai règle la fréquence des vérifications sur ce téléphone. Un délai court consomme plus de batterie.',
            ),
          ),
          for (final value in [2, 5, 10, 20, 30])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, value),
              child: Row(
                children: [
                  Expanded(child: Text('Toutes les $value secondes')),
                  if (value == syncSeconds)
                    const Icon(Icons.check, color: forest),
                ],
              ),
            ),
        ],
      ),
    );
    if (seconds != null &&
        seconds != syncSeconds &&
        mounted &&
        admin &&
        started == epoch) {
      await execute('setSyncSeconds', {'seconds': seconds});
    }
  }

  Future<void> requestAppStore() async {
    final values = await prompt(
      const Prompt(
        'Demander une application',
        'Dans l’App Store, ouvre la fiche de l’application, touche Partager puis Copier le lien. Colle le lien ici.',
        ['Lien App Store'],
        allowPaste: true,
        action: 'Demander',
      ),
    );
    if (values != null && mounted && !admin && !parent) {
      await execute('requestAppStore', {'link': values.first});
    }
  }

  Future<void> requestPlay() async {
    final values = await prompt(
      Prompt(
        'Demander sur Google Play',
        managedPlay
            ? 'Dans le Play Store, ouvre la fiche de l’application, puis choisis Partager et copie le lien.'
            : 'Colle le lien de la fiche du Play Store. Dès que ton parent accepte, la fiche s’ouvre et tu peux toucher « Installer ».',
        const ['Lien de la fiche Google Play'],
        allowPaste: true,
        action: managedPlay ? 'Continuer' : 'Demander',
      ),
    );
    if (values != null && mounted && !admin && !timedOut) {
      await submitPlay(values.first);
    }
  }

  Future<void> openApkCombo([String? name]) async {
    final started = epoch;
    final values = await prompt(
      Prompt(
        'Préparer un APK avec APKCombo',
        '${name ?? 'Colle le lien Google Play d’une application gratuite.'}\n\n'
            'Familly copiera le lien de la fiche. Colle-le sur APKCombo, un site tiers, puis génère le lien de téléchargement. Aucun compte Google n’est nécessaire.\n\n'
            'Choisis un APK complet de 200 Mio maximum. Reviens ici pour le faire vérifier par ton parent.',
        name == null ? const ['Lien de la fiche Google Play'] : const [],
        allowPaste: true,
        action: 'Copier le lien et ouvrir APKCombo',
      ),
    );
    if (values == null ||
        !active(started) ||
        !childHome ||
        !guarded ||
        managedPlay ||
        timedOut) {
      return;
    }
    await execute('openApkCombo', {
      'link': name == null
          ? values.first
          : 'https://play.google.com/store/apps/details?id=$name',
    });
  }

  Widget apkComboImport(String name) => Panel(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Import via APKCombo',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          Text(name),
          space,
          const Text(
            'Choisis le fichier .apk dans Téléchargements. Les fichiers XAPK et les APK fractionnés sont incompatibles. Ton parent devra approuver ce fichier avant son installation.',
          ),
          space,
          FilledButton.icon(
            onPressed: () =>
                execute('pick', {'packageName': name, 'apkCombo': true}),
            icon: const Icon(Icons.file_open_rounded),
            label: const Text('Choisir l’APK téléchargé'),
          ),
          TextButton(
            onPressed: () => openApkCombo(name),
            child: const Text('Rouvrir APKCombo'),
          ),
          TextButton(
            onPressed: () => execute('dismissPlay'),
            child: const Text('Annuler'),
          ),
        ],
      ),
    ),
  );

  Future<void> submitPlay(String link, {bool fdroid = false}) async {
    final managed = managedPlay;
    if (managed) {
      final started = epoch;
      final result = await prompt(
        Prompt(
          'Demander l’installation automatique ?',
          '$link\n\nSi ton parent accepte, le relais recevra l’identifiant de l’application et Google Play l’installera automatiquement. L’accord vaut aussi pour les autres appareils compatibles de ton groupe. Tu ne pourras pas la supprimer tant que ton organisation l’impose.',
          const [],
          action: 'Demander',
        ),
      );
      if (result == null || !active(started) || !childHome || !managedPlay) {
        return;
      }
    }
    await execute('requestPlay', {
      'link': link,
      if (managed) 'managedConsent': true,
      if (!managed && fdroid) 'prepareApk': true,
    });
  }

  Future<void> push(bool active) async {
    final started = epoch;
    if (active && !ios) {
      if (await channel.invokeMethod<bool>('requestPushPermission') != true) {
        return;
      }
    }
    if (mounted && admin && started == epoch) {
      await execute(active ? 'enablePush' : 'disablePush');
    }
  }

  Future<void> configurePlayClicks(bool active) async {
    if (active &&
        await prompt(
              const Prompt(
                'Signaler les tentatives Google Play',
                'Le service d’accessibilité de Familly MDM lit les libellés des clics du Play Store pour repérer « Installer ». Il enregistre la tentative et, si disponible, l’identifiant de l’application. Le relais transmet la demande chiffrée au parent associé. Le service ne lit pas les fenêtres et ne clique pas à votre place.\n\n'
                    'Si vous acceptez une demande identifiée, Familly ouvre la fiche correspondante dans Google Play. L’enfant doit alors toucher « Installer ».\n\n'
                    'Pour accepter, activez « Familly MDM · Demandes Play Store » dans les réglages Android. Vous pourrez désactiver le service au même endroit.',
                [],
                action: 'Accepter et continuer',
              ),
            ) ==
            null) {
      return;
    }
    if (mounted && admin) await execute('playClicks', {'active': active});
  }

  VoidCallback? playListing(RowData item) {
    final appStore = item['source'] == 'appstore';
    final status = requestStatus(item);
    if (appStore && ios && !parent && status == 'approved') {
      return () => execute('openAppStore', {'id': item['id']});
    }
    if (!parent &&
        !ios &&
        item['source'] == 'play' &&
        (status == 'approved' ||
            status == 'installed' ||
            status == 'withdrawn') &&
        !managedPlayRequest(item)) {
      if (item['playAction'] == 'renew' && childHome && guarded) {
        return () => submitPlay(
          'https://play.google.com/store/apps/details?id=${item['packageName']}',
        );
      }
      if (status != 'withdrawn' &&
          (item['playAction'] == 'open' || item['playAction'] == 'check')) {
        return () => execute('openApprovedPlay', {'id': item['id']});
      }
      return null;
    }
    if (!admin ||
        status == 'withdrawn' ||
        (!appStore && item['source'] != 'play') ||
        item['packageName'] == '') {
      return null;
    }
    final packageName = item['packageName'] as String;
    if (parent) {
      return () => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) =>
              PlayListingPage(packageName: packageName, appStore: appStore),
        ),
      );
    }
    if (appStore || managedPlayRequest(item)) return null;
    return () => execute('openPlay', {'packageName': packageName});
  }

  VoidCallback? archiveAction(RowData item) {
    if (parent || ios || !guarded || managedPlayRequest(item)) return null;
    if (item['archiveAction'] == 'pick' && item['source'] == null) {
      return () => execute('pick', {'packageName': item['packageName']});
    }
    if (requestStatus(item) == 'withdrawn') return null;
    if (item['archiveAction'] == 'install' ||
        item['archiveAction'] == 'update') {
      return () => execute('installArchive', {'id': item['id']});
    }
    return null;
  }

  Future<void> changePassword() async {
    final values = await prompt(
      const Prompt(
        'Changer le mot de passe',
        'Choisissez 10 à 128 caractères.',
        [
          'Mot de passe actuel',
          'Nouveau mot de passe',
          'Confirmer le mot de passe',
        ],
        hidden: {0, 1, 2},
      ),
    );
    if (values == null) return;
    if (values[1] != values[2]) {
      return notify('Les deux mots de passe sont différents.');
    }
    await execute('change', {'current': values[0], 'password': values[1]});
  }

  Future<void> shareScreen() async {
    if (sharing) return execute('stopScreenShare');
    if (!online) {
      notify(
        'Demande au parent d’associer ce téléphone et de configurer le relais familial sur les deux appareils.',
      );
      return;
    }
    final started = epoch;
    final inviteId = screenInvite;
    final duration = await showDialog<ShareDuration>(
      context: context,
      builder: (_) => const ScreenShareDialog(),
    );
    if (duration != null &&
        mounted &&
        started == epoch &&
        online &&
        !admin &&
        !sharing &&
        !parent) {
      if (inviteId != screenInvite) {
        notify('La demande de partage a changé ou a expiré.');
        return;
      }
      await execute('startScreenShare', {
        'untilLock': duration == ShareDuration.untilLock,
        'inviteId': ?inviteId,
      });
    }
  }

  Future<void> viewScreen(RowData child) async {
    if (!parent || !admin) return;
    if (!online) {
      notify(
        'Configurez le relais familial dans Réglages sur les deux téléphones.',
      );
      return;
    }
    final device = child['channel'] as String;
    screenRequests.removeWhere((_, request) => request.pending == null);
    final request = screenRequests.putIfAbsent(device, ScreenRequest.new);
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => SharedScreen(
          name: child['name'] as String,
          request: request,
          invite: () async => (await channel.invokeMethod<String>(
            'inviteScreen',
            {'channel': device},
          ))!,
          readReply: (id) => channel.invokeMethod<bool>('screenReply', {
            'channel': device,
            'id': id,
          }),
          readFrame: (previous) => channel.invokeMapMethod<Object?, Object?>(
            'screenFrame',
            {'channel': device, 'previous': ?previous},
          ),
        ),
      ),
    );
    if (mounted && admin) await load();
  }

  Future<void> switchToChild() async {
    final started = epoch;
    final confirmed = await prompt(
      const Prompt(
        'Passer en mode Enfant ?',
        'Ce téléphone pourra envoyer des demandes. Le mot de passe administrateur sera conservé.',
        [],
        action: 'Confirmer',
      ),
    );
    if (confirmed != null && mounted && started == epoch && admin && parent) {
      await execute('switchToChild');
    }
  }

  Future<void> switchToParent() async {
    final started = epoch;
    final confirmed = await prompt(
      const Prompt(
        'Passer en mode Parent ?',
        'Vous pourrez associer le téléphone de votre enfant et répondre à ses demandes. '
            'Votre mot de passe reste le même. Les demandes locales ne seront plus affichées.',
        [],
        action: 'Confirmer',
      ),
    );
    if (confirmed != null && mounted && started == epoch && admin) {
      await execute('switchToParent');
    }
  }

  Future<void> protection(bool active) async {
    if (!active &&
        await prompt(
              const Prompt(
                'Désactiver la protection ?',
                'Les boutiques et les installations directes seront à nouveau accessibles sans accord. Réactivez la protection avant de rendre le téléphone.',
                [],
                action: 'Désactiver',
              ),
            ) ==
            null) {
      return;
    }
    await execute('protection', {'active': active});
  }

  Future<void> composeMessage([String? initialChannel]) async {
    if (!parent || !admin || busy || children.isEmpty) return;
    if (!online) {
      await configureRelay();
      return;
    }
    final started = epoch;
    final devices = children;
    final recipient = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MessageComposer(
        devices: devices,
        initialChannel: initialChannel,
        onSend: (id, text) async {
          if (!active(started) ||
              !admin ||
              !parent ||
              !online ||
              !children.any((child) => child['channel'] == id)) {
            throw PlatformException(
              code: 'mdm',
              message: 'Téléphone indisponible.',
            );
          }
          await channel.invokeMethod<void>('sendChildMessage', {
            'channel': id,
            'text': text,
          });
        },
      ),
    );
    if (recipient != null && active(started) && admin) {
      final name = devices.firstWhere(
        (child) => child['channel'] == recipient,
      )['name'];
      notify('Message envoyé au relais pour $name.');
    }
  }

  Future<void> enableChildAlerts() async {
    final started = epoch;
    try {
      final granted = await channel.invokeMethod<bool>(
        'requestChildNotifications',
      );
      if (!active(started) || !childHome) return;
      await load();
      if (!active(started)) return;
      notify(
        granted == true ? 'Notifications activées.' : 'Tu peux toujours lire les messages dans Familly. Pour les alertes, vérifie les réglages de notifications du téléphone.',
      );
    } on PlatformException catch (error) {
      if (active(started)) {
        notify(error.message ?? 'Notifications indisponibles.');
      }
    }
  }

  Future<void> showNotices({bool history = false}) async {
    if (!mounted ||
        !childHome ||
        showingNotices ||
        busy ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final items = history
        ? notices
        : notices
              .where(
                (item) =>
                    item['read'] != true &&
                    !presentedNotices.contains(item['id']),
              )
              .toList();
    if (items.isEmpty) return;
    final ids = items.map((item) => item['id'] as String).toList();
    final started = epoch;
    showingNotices = true;
    presentedNotices.addAll(ids);
    try {
      final read = await showDialog<bool>(
        context: context,
        barrierDismissible:
            history || !items.any((item) => item['kind'] == 'message'),
        builder: (_) => ChildNoticeDialog(items, history: history),
      );
      if (read == true &&
          active(started) &&
          childHome &&
          items.any((i) => i['read'] != true)) {
        await channel.invokeMethod<void>('readChildNotices', {'ids': ids});
        if (active(started)) await load();
      }
    } on PlatformException {
      if (active(started)) {
        notify('Lecture non enregistrée. Tu peux rouvrir tes notifications.');
      }
    } finally {
      if (mounted) setState(() => showingNotices = false);
    }
  }

  Widget get status => managedPlay
      ? const BannerPanel(
          'Managed Google Play',
          'Android Device Policy gère les installations. Associez le canal de ce téléphone à sa règle Google sur le relais.',
          icon: Icons.verified_user_outlined,
        )
      : BannerPanel(
          guarded
              ? 'Accord parental requis'
              : owner
              ? 'Contrôle désactivé'
              : 'Mode limité',
          guarded
              ? 'Toute nouvelle demande doit être validée par un parent avant l’installation.'
              : owner
              ? 'Les installations sont possibles sans accord. Réactivez la protection dans les réglages.'
              : 'Ce téléphone est en mode Enfant. Les installations externes restent possibles.',
          warning: !guarded,
          icon: guarded ? Icons.verified_user_outlined : Icons.info_outline,
        );

  List<Widget> get dashboard {
    final locked = admin && !parent && time?['locked'] == true;
    final waiting = requests
        .where((r) => requestStatus(r) == 'pending')
        .toList();
    final batches = groupRequests(
      waiting,
      parent && online ? roster?.assignments ?? {} : {},
      roster?.platforms ?? {},
    );
    final history = requests.where((r) => requestStatus(r) != 'pending');
    final canImport = parent ? children.isNotEmpty : linked && !managedPlay;
    return [
      if (screenInvite case final String id)
        ScreenInvitationCard(
          onAccept: shareScreen,
          onDecline: () => execute('declineScreenInvite', {'id': id}),
        ),
      if (parent && children.isNotEmpty)
        ParentOverview(
          devices: children.length,
          online: online,
          notifications: state!['pushEnabled'] == true,
          onMessage: composeMessage,
          onNotifications: state!['pushEnabled'] == true
              ? () => setState(() => tab = 2)
              : () => push(true),
        )
      else if (parent)
        const BannerPanel(
          'Mode Parent',
          'Associez le téléphone de votre enfant pour recevoir ses demandes et lui envoyer un message.',
          icon: Icons.family_restroom_rounded,
        )
      else if (childHome && time == null)
        KidWelcome(ios: ios, managedPlay: managedPlay, online: online)
      else if (childHome && managedPlay)
        BannerPanel(
          'Managed Google Play',
          online
              ? 'Demande une application. Google Play l’installera automatiquement après l’accord de ton parent.'
              : 'Un parent doit associer ce téléphone et configurer le relais familial.',
          icon: Icons.shop_outlined,
          warning: !online,
        )
      else if (admin && !locked)
        status,
      if (!locked && (admin || time == null || managedPlay)) space,
      if (time?['warning'] case final String warning
          when warning.isNotEmpty) ...[
        BannerPanel('Protection incomplète', warning, warning: true),
        space,
      ],
      if (time != null) RemainingTime(time!, paused: admin, guarded: guarded),
      if (childHome && notices.isNotEmpty) noticeHistory,
      if (childHome &&
          linked &&
          !ios &&
          !owner &&
          state?['childMessageWindow'] == false)
        KidTile(
          title: 'Afficher les messages pendant les jeux',
          color: KidTileColor.violet,
          icon: Icons.picture_in_picture_alt_rounded,
          onTap: () => execute('requestChildMessageWindow'),
          detail: 'Choisis Familly MDM avec ton parent pour activer les fenêtres de message.',
        ),
      if (childHome && linked && state?['childNotifications'] == false)
        KidTile(
          title: 'Activer les notifications',
          icon: Icons.notifications_active_rounded,
          color: KidTileColor.honey,
          onTap: enableChildAlerts,
          detail: ios
              ? 'Ton iPhone te prévient quand il reçoit un message.'
              : 'Ton téléphone te prévient quand ton parent te répond.',
        ),
      if (locked) ...[
        if (time!['accessBlocked'] == true) ...[
          FilledButton.icon(
            onPressed: () => execute('restoreAccess'),
            icon: const Icon(Icons.lock_open_rounded),
            label: const Text('Rétablir l’accès à ce téléphone'),
          ),
          if (time!['remaining'] == 0) ...[
            const SizedBox(height: 8),
            const Text(
              'Le temps est aussi écoulé. Touchez ensuite '
              '« Modifier le temps d’écran ».',
            ),
          ],
          space,
        ] else
          option(
            'Modifier le temps d’écran',
            Icons.more_time_rounded,
            configureTime,
            'Augmentez « Durée par jour » puis touchez « Enregistrer ». '
                'La nouvelle limite s’applique chaque jour.',
          ),
        androidSettings,
        status,
        space,
      ],
      if (parent && admin && managedChildren.isNotEmpty)
        AccessActions(devices: managedChildren, onChange: manageAccess),
      if (admin && family != null && (family!.waiting || family!.denied))
        ...familyPanels,
      if (parent &&
          admin &&
          family?.approved == true &&
          (children.isEmpty || family!.pending.isNotEmpty || familyMissing))
        option(
          family!.pending.isEmpty
              ? 'Ma famille'
              : 'Appareils à valider · ${family!.pending.length}',
          Icons.family_restroom_rounded,
          () => setState(() => tab = 1),
          familyMissing
              ? familyError!.message
              : family!.pending.isEmpty
              ? 'Afficher le code Famille et créer un groupe enfant.'
              : 'Vérifiez les nouveaux téléphones.',
        ),
      if (parent && admin && familyLoaded && family == null)
        ...familySetupOptions
      else if (parent && children.isEmpty && family == null)
        FilledButton.icon(
          onPressed: addChild,
          icon: const Icon(Icons.add),
          label: const Text('Associer un téléphone'),
        ),
      if (!parent && !admin) ...[
        if (sharing) ...[
          Text(
            state?['screenUntilLock'] == true
                ? 'Les parents associés peuvent voir ton écran à tout moment jusqu’au verrouillage. Ouvre l’application à montrer.'
                : 'Partage en cours pour 2 minutes maximum. Ouvre l’application à montrer.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: shareScreen,
            icon: const Icon(Icons.stop_screen_share_outlined),
            label: const Text('Arrêter le partage'),
          ),
          space,
        ],
        if (state?['fdroid']
            case {'name': final String name, 'phase': final String phase}
            when guarded)
          fdroidProgress(name, phase),
        if (guarded || managedPlay) ...[
          if (state?['apkCombo'] case final String name
              when name.isNotEmpty && !managedPlay)
            apkComboImport(name)
          else if (state?['playShare'] case final String name
              when name.isNotEmpty)
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Fiche Google Play partagée',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(name),
                    if (!managedPlay)
                      const Text(
                        'Quand ton parent accepte, le Play Store s’ouvre. Tu as cinq minutes pour toucher « Installer ».',
                      ),
                    space,
                    FilledButton(
                      onPressed: () => submitPlay(
                        'https://play.google.com/store/apps/details?id=$name',
                      ),
                      child: const Text('Demander cette application'),
                    ),
                    if (!managedPlay)
                      OutlinedButton(
                        onPressed: () => execute('pick', {'packageName': name}),
                        child: const Text(
                          'Choisir son APK pour l’installation automatique',
                        ),
                      ),
                    if (!managedPlay)
                      TextButton(
                        onPressed: () => openApkCombo(name),
                        child: const Text('Préparer un APK avec APKCombo'),
                      ),
                    if (!managedPlay)
                      TextButton(
                        onPressed: () => submitPlay(
                          'https://play.google.com/store/apps/details?id=$name',
                          fdroid: true,
                        ),
                        child: const Text('Télécharger un APK depuis F-Droid'),
                      ),
                    TextButton(
                      onPressed: () => execute('dismissPlay'),
                      child: const Text('Annuler'),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            KidTile(
              title: 'Demander sur Google Play',
              icon: Icons.shop_rounded,
              color: KidTileColor.lagoon,
              onTap: requestPlay,
              detail: 'Partage la fiche ou colle son lien.',
            ),
            if (!managedPlay)
              TextButton(
                onPressed: () => openApkCombo(),
                child: const Text('Préparer un APK avec APKCombo'),
              ),
          ],
        ],
        if (!managedPlay && (state?['apkCombo'] ?? '') == '')
          KidTile(
            title: 'Demander une application',
            icon: Icons.extension_rounded,
            color: KidTileColor.violet,
            onTap: ios ? requestAppStore : () => execute('pick'),
            detail: ios
                ? 'Colle le lien de l’appli depuis l’App Store.'
                : guarded && state?['autoUpdates'] != false
                ? 'Choisis un APK. Les mises à jour du même éditeur peuvent être automatiques.'
                : 'Choisis un fichier APK sur ton téléphone.',
          ),
        if (!ios && !sharing && screenInvite == null) ...[
          KidTile(
            title: 'Partager mon écran',
            icon: Icons.screen_share_rounded,
            color: KidTileColor.peach,
            onTap: shareScreen,
            detail: 'Tu choisis quand le montrer à ton parent.',
          ),
          if (state?['screenFailure'] case final String message
              when message.isNotEmpty)
            Text(message, style: const TextStyle(color: amber)),
        ],
      ],
      if (online || canImport)
        MailboxActions(
          parent: parent,
          onImport: canImport ? importMessage : null,
          sync: online
              ? () => execute(
                  'sync',
                  ios && parent ? {'refreshRequests': true} : null,
                )
              : null,
        ),
      SectionTitle('En attente · ${batches.length}'),
      if (waiting.isEmpty)
        const Panel(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: mint,
                  foregroundColor: forest,
                  child: Icon(Icons.done_all_rounded),
                ),
                SizedBox(width: 12),
                Expanded(child: Text('Aucune demande en attente.')),
              ],
            ),
          ),
        ),
      for (final batch in batches) pendingCard(batch),
      if (history.isNotEmpty) const SectionTitle('Historique'),
      for (final item in history)
        AppRequest(
          item,
          key: item['id'] == null
              ? null
              : parent
              ? ValueKey((item['channel'], item['id']))
              : ValueKey(item['id']),
          openPlay: playListing(item),
          installArchive: archiveAction(item),
          checkDelivery:
              parent &&
                  online &&
                  managedPlayRequest(item) &&
                  requestStatus(item) == 'approved' &&
                  item['sent'] == true
              ? () => execute('managedPlayStatus', {
                  'channel': item['channel'],
                  'id': item['id'],
                })
              : null,
          share: parent && !managedPlayRequest(item) && item['answer'] != null
              ? () => showCode(context, item['answer'] as String)
              : null,
        ),
    ];
  }

  Widget get noticeHistory => KidTile(
    title: 'Mes notifications',
    detail: noticePreview(notices.first),
    color: KidTileColor.honey,
    icon: Icons.mark_email_unread_rounded,
    unread: notices.where((item) => item['read'] != true).length,
    onTap: () => showNotices(history: true),
  );

  Widget fdroidProgress(String name, String phase) {
    final link = 'https://play.google.com/store/apps/details?id=$name';
    final details = state!['fdroid'] as RowData;
    final bytes = int.tryParse(details['bytes'] as String? ?? '') ?? 0;
    final size = (bytes / (1024 * 1024)).ceil();
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (phase == 'error') ...[
              Text(details['error'] as String),
              space,
              FilledButton(
                onPressed: () => submitPlay(link, fdroid: true),
                child: const Text('Réessayer'),
              ),
              OutlinedButton(
                onPressed: () => execute('pick', {'packageName': name}),
                child: const Text('Choisir un APK de l’éditeur'),
              ),
              TextButton(
                onPressed: () => execute('requestPlay', {'link': link}),
                child: const Text('Demander seulement l’accord Google Play'),
              ),
              const Text(
                'Après l’accord, touche « Installer » dans Google Play.',
              ),
            ] else ...[
              Text(
                phase == 'download'
                    ? 'Téléchargement et vérification de la version F-Droid ($size Mio)…'
                    : 'Recherche dans le catalogue signé de F-Droid…',
              ),
              space,
              const LinearProgressIndicator(),
              space,
              const Text(
                'La demande sera prête après vérification. Seul ton parent peut autoriser l’installation.',
              ),
            ],
            TextButton(
              onPressed: () => execute('dismissPlay', {'packageName': name}),
              child: Text(phase == 'error' ? 'Fermer' : 'Annuler'),
            ),
          ],
        ),
      ),
    );
  }

  Widget pendingCard(List<RowData> batch) {
    final item = batch.first;
    final child = roster?.groups[roster?.assignments[item['channel']]];
    final peers = approvalPeers(batch);
    final title = peers.isNotEmpty
        ? "Demande sur ${batch.map((e) => e['child']).join(' · ')}\nAccord aussi pour ${peers.map((id) => roster!.names[id]).join(' · ')}"
        : batch.length == 1
        ? item['child']
        : "${batch.length} appareils · ${batch.map((e) => e['child']).join(' · ')}";
    return AppRequest(
      child == null ? item : {...item, 'child': '$child · $title'},
      key: parent
          ? ValueKey((item['channel'], item['id']))
          : ValueKey(item['id']),
      limited: !parent && !guarded && !ios,
      openPlay: playListing(item),
      decide: admin && (parent || !managedPlayRequest(item))
          ? (approve) => decide(batch, approve)
          : null,
      share: !parent && linked && !managedPlayRequest(item)
          ? () => execute('request', {'id': item['id']})
          : null,
    );
  }

  List<Widget> get devices => [
    ...familyPanels,
    const SectionTitle('Téléphones des enfants'),
    if (managedChildren.length > 1)
      AccessActions(devices: managedChildren, onChange: manageAccess),
    for (final child in children)
      Panel(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: kidLilac,
                    foregroundColor: indigo,
                    child: Icon(
                      child['platform'] == 'ios'
                          ? Icons.phone_iphone_rounded
                          : Icons.phone_android_rounded,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text(
                          child['name'] as String,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (roster != null)
                          Text(
                            roster!.childOf(child['channel'] as String) ??
                                'Sans groupe',
                            style: const TextStyle(
                              color: forest,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Retirer',
                    onPressed: () => remove(child['channel'] as String),
                    icon: const Icon(Icons.link_off_rounded),
                  ),
                ],
              ),
              space,
              OutlinedButton.icon(
                key: ValueKey(('message', child['channel'] as String)),
                onPressed: () => composeMessage(child['channel'] as String),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                label: Text(
                  online ? 'Envoyer un message' : 'Configurer le relais',
                ),
              ),
              const SizedBox(height: 12),
              if (child['platform'] == 'ios')
                const Text(
                  'iPhone · Mode limité. Les messages et les demandes App Store sont disponibles. Le blocage à distance est indisponible.',
                )
              else ...[
                OutlinedButton.icon(
                  onPressed: () => viewScreen(child),
                  icon: const Icon(Icons.screen_share_outlined, size: 20),
                  label: const Text('Voir l’écran'),
                ),
                const SizedBox(height: 12),
                PhoneAccessButton(
                  key: ValueKey(child['channel'] as String),
                  device: child,
                  onChange: (blocked) =>
                      manageAccess(blocked, device: child['channel'] as String),
                ),
                const Divider(height: 32),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Temps d’écran'),
                  subtitle: Text(switch (_childSettings(child)) {
                    final settings? =>
                      '${settings.time['minutes']} min par jour',
                    null => 'Toucher pour charger les réglages',
                  }),
                  onTap: () => manageChildTime(child),
                  trailing: IconButton(
                    tooltip: 'Modifier et appliquer à plusieurs téléphones',
                    onPressed: () => manageChildTime(child),
                    icon: const Icon(Icons.tune_rounded, color: forest),
                  ),
                ),
                if (_childSettings(child) case final settings?)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Contrôler les installations'),
                    subtitle: const Text('Exiger l’accord d’un parent'),
                    value: settings.protected,
                    onChanged: (value) => setChildProtection(child, value),
                  )
                else
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Contrôler les installations'),
                    subtitle: const Text('Vérifier l’état et modifier'),
                    trailing: const Icon(Icons.sync, color: forest),
                    onTap: () => setChildProtection(child),
                  ),
                AutomaticUpdatesTile(
                  remote: true,
                  allowed: child['autoUpdates'] != false,
                  pending: child['autoUpdatesPending'] == true,
                  protected:
                      (child['settings'] as RowData?)?['protected'] != false,
                  onChanged: online
                      ? (allowed) => execute('setChildUpdates', {
                          'channel': child['channel'],
                          'allowed': allowed,
                        })
                      : null,
                ),
                if (canResetChild(child)) ...[
                  const Divider(),
                  FactoryResetTile(
                    key: ValueKey(('reset', child['channel'] as String)),
                    onTap: () => factoryReset(child),
                  ),
                ],
                const Divider(),
                const SizedBox(height: 8),
                Text(
                  'Applications installées',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (child['apps'] is! List || (child['apps'] as List).isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Liste en attente. Synchronisez le téléphone de l’enfant.',
                    ),
                  ),
                for (final app in rows(child['apps']))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(app['label'] as String),
                    subtitle: Text(app['packageName'] as String),
                    leading: Switch(
                      value: app['blocked'] != true,
                      onChanged: (allowed) => execute('setChildApp', {
                        'channel': child['channel'],
                        'packageName': app['packageName'],
                        'blocked': !allowed,
                      }),
                    ),
                    trailing: IconButton(
                      tooltip: 'Désinstaller à distance',
                      onPressed: () => uninstallChildApp(child, app),
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: Colors.red,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    if (family == null || family!.approved && !familyMissing)
      FilledButton.icon(
        onPressed: family?.approved == true ? showFamilyCode : addChild,
        icon: const Icon(Icons.add),
        label: const Text('Associer un téléphone'),
      ),
  ];

  List<Widget> get installedApps => [
    const SectionTitle('Accès aux applications'),
    if (!owner)
      status
    else ...[
      if (state?['cleanup'] case final String summary when summary.isNotEmpty)
        Panel(
          child: ListTile(
            leading: const Icon(
              Icons.cleaning_services_outlined,
              color: forest,
            ),
            title: const Text('Nettoyage initial'),
            subtitle: Text(summary),
          ),
        ),
      const Text(
        'Coupez l’accès à une application sans supprimer ses données. Les applications système, la supervision Google, la galerie et l’appareil photo sont exclus.',
      ),
      space,
      if (apps == null)
        TextButton(
          onPressed: () => execute('apps'),
          child: const Text('Charger les applications'),
        ),
      if (apps?.isEmpty == true)
        const Text('Aucune application à gérer sur ce téléphone.'),
      for (final app in apps ?? <RowData>[])
        Panel(
          child: SwitchListTile(
            title: Text(app['label'] as String),
            subtitle: Text(app['packageName'] as String),
            value: app['blocked'] == false,
            onChanged: (value) => execute('suspend', {
              'packageName': app['packageName'],
              'blocked': !value,
            }),
          ),
        ),
    ],
  ];

  Widget option(
    String title,
    IconData icon,
    VoidCallback action, [
    String? subtitle,
  ]) => Panel(
    child: ListTile(
      leading: CircleAvatar(
        backgroundColor: kidLilac,
        foregroundColor: indigo,
        child: Icon(icon, size: 21),
      ),
      title: Text(title),
      onTap: action,
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
    ),
  );

  Widget get androidSettings => option(
    'Paramètres Android',
    Icons.settings_outlined,
    openAndroidSettings,
    '5 min maximum pour régler le Wi-Fi ou le Bluetooth. '
        'L’accès de l’enfant reste inchangé.',
  );

  List<Widget> get settings => [
    ...familyPanels,
    if (!parent || canCheckUpdates || (!parentOnly && children.isEmpty))
      const SectionTitle('Ce téléphone'),
    if (family == null && parent && !parentOnly && children.isEmpty && !owner)
      option(
        'Passer en mode Enfant',
        Icons.face_outlined,
        switchToChild,
        'Ce téléphone est actuellement en mode Parent.',
      ),
    if (!parent) ...[
      if (state?['deviceWarning'] case final String warning
          when owner && warning.isNotEmpty)
        BannerPanel(
          'Protection à vérifier',
          warning,
          icon: Icons.warning_amber_rounded,
          warning: true,
        ),
      if (!owner && family == null)
        option(
          'Passer en mode Parent',
          Icons.person_outline,
          switchToParent,
          'Ce téléphone est actuellement en mode Enfant.',
        ),
      if (time != null) ...[
        androidSettings,
        option(
          'Temps d’écran',
          Icons.timer_outlined,
          configureTime,
          '${time!['minutes']} min par jour · Appels et exercices',
        ),
        if (state?['catalog'] case final RowData catalog
            when admin && catalog.isNotEmpty)
          ExerciseCatalog(
            catalog,
            onRefresh: busy || pendingChecks.contains('refreshCatalog')
                ? null
                : () => checkUpdates('refreshCatalog'),
          ),
        option(
          'Compte Google enfant',
          Icons.supervisor_account_outlined,
          connectGoogleChild,
          'Ajouter un compte, reprendre la supervision Family Link ou vérifier les services Google Play.',
        ),
        if (time!['filter'] != true)
          option(
            'Activer les appels autorisés',
            Icons.phone_locked,
            () => phone('callFilter'),
            'Accordez à Familly MDM la redirection des appels. Sans cette autorisation, seules les urgences restent disponibles pendant la pause.',
          )
        else
          const Panel(
            child: ListTile(
              leading: Icon(Icons.phone_enabled_outlined, color: forest),
              title: Text('Filtrage des appels actif'),
              subtitle: Text(
                'Gardez l’application Téléphone préinstallée par défaut.',
              ),
            ),
          ),
      ],
      if (owner)
        Panel(
          child: SwitchListTile(
            title: const Text('Contrôler les installations'),
            subtitle: Text(
              state?['debug'] == true
                  ? 'Version de test avec débogage autorisé.'
                  : 'Exige votre accord pour les nouvelles applications et bloque le débogage.',
            ),
            value: guarded,
            onChanged: protection,
          ),
        )
      else
        status,
      if (owner)
        Panel(
          child: AutomaticUpdatesTile(
            allowed: state?['autoUpdates'] != false,
            protected: guarded,
            onChanged: (allowed) =>
                execute('autoUpdates', {'allowed': allowed}),
          ),
        ),
      if (owner && (guarded || state?['playConsent'] == true))
        Panel(
          child: SwitchListTile(
            title: const Text('Tentatives Google Play'),
            subtitle: Text(
              state?['playClicks'] == true
                  ? 'Les clics « Installer » reconnus sont signalés au parent quand le contrôle est actif.'
                  : state?['playConsent'] == true
                  ? 'Service Android inactif. Désactivez puis réactivez ce réglage pour ouvrir Accessibilité.'
                  : 'Signaler les clics « Installer » reconnus dans le Play Store via l’accessibilité Android.',
            ),
            value: state?['playConsent'] == true,
            onChanged: configurePlayClicks,
          ),
        ),
    ],
    if (canCheckUpdates)
      AppUpdatePanel(
        appName: appName,
        version: state!['appVersion'] as String,
        status: state?['appUpdate'] as RowData? ?? const {},
        owner: owner,
        guarded: guarded,
        autoUpdates: state?['autoUpdates'] != false,
        checking:
            pendingChecks.contains('checkAppUpdate') ||
            pendingChecks.contains('forceAppUpdate'),
        onCheck: () => checkUpdates(
          owner && guarded ? 'forceAppUpdate' : 'checkAppUpdate',
        ),
      ),
    const SectionTitle('Validation à distance'),
    if (!parent) ...[
      option(
        'Code d’association',
        Icons.phonelink_lock,
        () => execute('pairCode'),
        'QR code à scanner ou code à saisir sur le téléphone du parent.',
      ),
      if (managedPlay && linked)
        option(
          'Association Managed Google Play',
          Icons.verified_user_outlined,
          () => execute('managedPlayBinding'),
          'Afficher le canal et la clé privée à configurer sur le relais.',
        ),
      if (linked)
        option('Révoquer le code', Icons.link_off, () => remove('local')),
    ],
    if (family != null)
      Panel(
        child: ListTile(
          leading: const Icon(Icons.cloud_done_outlined),
          title: const Text('Relais familial'),
          subtitle: Text(family!.server),
        ),
      )
    else
      option(
        'Relais familial',
        Icons.cloud_outlined,
        configureRelay,
        state?['relay'] == true
            ? state!['server'] as String
            : 'Inactif · Validez l’adresse pour activer la synchronisation',
      ),
    if (state?['relay'] == true && state?['syncSeconds'] != null)
      option(
        'Vérification du relais',
        Icons.sync,
        configureSync,
        'Toutes les $syncSeconds secondes sur ce téléphone',
      ),
    if (parent)
      Panel(
        child: SwitchListTile(
          title: const Text('Notifications des demandes'),
          subtitle: Text(
            !online
                ? 'Associez un téléphone et configurez le relais familial.'
                : pushStatus,
          ),
          value: state?['pushEnabled'] == true,
          onChanged: online || state?['pushEnabled'] == true ? push : null,
        ),
      ),
    const SectionTitle('Administration'),
    if (parent && state?['deviceUnlockAvailable'] != null)
      Panel(
        child: SwitchListTile(
          title: const Text('Déverrouillage du téléphone'),
          subtitle: Text(
            state?['deviceUnlockAvailable'] != true
                ? 'Configurez d’abord un code de verrouillage sur ce téléphone.'
                : ios
                ? 'Autoriser Face ID, Touch ID ou le code de cet iPhone à ouvrir l’espace parent.'
                : 'Autoriser la biométrie ou le verrouillage Android à ouvrir l’espace parent.',
          ),
          value: state?['deviceUnlock'] == true,
          onChanged:
              state?['deviceUnlockAvailable'] == true ||
                  state?['deviceUnlock'] == true
              ? (enabled) => execute('setDeviceUnlock', {'enabled': enabled})
              : null,
        ),
      ),
    if (parent && state?['parentIdleMs'] is int)
      Panel(
        child: SwitchListTile(
          title: const Text('Verrouillage automatique'),
          subtitle: const Text(
            'Après 30 secondes d’inactivité, même en arrière-plan. '
            'Si vous désactivez cette option, utilisez le cadenas ou fermez complètement l’application.',
          ),
          value: parentAutoLock,
          onChanged: (enabled) =>
              execute('setParentAutoLock', {'enabled': enabled}),
        ),
      ),
    option('Changer le mot de passe', Icons.password_rounded, changePassword),
    if (!parent)
      option('Effacer l’historique', Icons.delete_outline, () async {
        if (await prompt(
              const Prompt(
                'Effacer l’historique ?',
                'Les demandes en attente seront conservées.',
                [],
                action: 'Effacer',
              ),
            ) !=
            null) {
          await execute('clear');
        }
      }),
    if (owner && !parent)
      Panel(
        child: FactoryResetTile(
          onTap: state?['canFactoryReset'] == true ? factoryReset : null,
          onRequestPermission: state?['canRequestResetPermission'] == true
              ? () => execute('requestResetPermission')
              : null,
        ),
      ),
    option(
      'Verrouiller',
      Icons.lock_outline,
      lock,
      parent ? 'Fermer immédiatement la session parent.' : 'Verrouillage automatique après deux minutes ou en quittant l’application.',
    ),
  ];

  List<Widget> get page {
    if (!configured || login) {
      return [
        EntryForm(
          key: ValueKey((configured, epoch)),
          create: !configured,
          owner: owner,
          parentChoice: setupParent,
          parentOnly: parentOnly,
          onRoleChanged: (value) => setState(() => setupParent = value),
          familySetup: !configured && supportsFamily,
          unlockDevice:
              login &&
                  parent &&
                  state?['deviceUnlock'] == true &&
                  state?['deviceUnlockAvailable'] == true
              ? () => execute('unlockDevice')
              : null,
          onSubmit: (password, parent, cleanup, {required createFamily}) {
            final args = <String, Object?>{
              'password': password,
              if (!configured) 'parent': parent,
              if (!configured && owner) 'cleanup': cleanup,
              if (!configured && owner && supportsFamily) 'deferFinish': true,
            };
            if (!configured && supportsFamily) {
              setupFamily(creation: args, create: createFamily);
            } else {
              execute(configured ? 'unlock' : 'create', args);
            }
          },
        ),
        if (login && !parent && !setupPending)
          TextButton(
            onPressed: () => setState(() => unlocking = false),
            child: const Text('Annuler'),
          ),
      ];
    }
    if (admin && setupPending) return familyPanels;
    if (timedOut) {
      return [
        TimeOut(
          time!,
          onAnswer: busy
              ? null
              : (id, choice) =>
                    execute('answerExercise', {'id': id, 'choice': choice}),
          onCall: (number) => phone('call', number),
          onEmergency: () => phone('emergency'),
        ),
        if (notices.isNotEmpty) noticeHistory,
      ];
    }
    if (!admin || tab == 0) return dashboard;
    if (tab == 1) return parent ? devices : installedApps;
    return settings;
  }

  Widget pageList(double gutter) {
    final content = page;
    // A section heading already includes its own space above the title.
    final top = content.firstOrNull is SectionTitle ? 0.0 : 12.0;
    return ListView(
      key: ValueKey((tab, admin, login, timedOut)),
      padding: EdgeInsets.fromLTRB(gutter, top, gutter, 32),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    final problem = failure;
    final width =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    final gutter = pageGutter(width);
    final outside = width > pageWidth ? (width - pageWidth) / 2 : 0.0;
    final edge = gutter + outside;
    // ModalRoute also rebuilds this page when an unrelated form closes.
    // Wait for that form and any active native operation before presenting a batch.
    if (childHome &&
        !busy &&
        !showingNotices &&
        ModalRoute.isCurrentOf(context) == true &&
        notices.any(
          (item) =>
              item['read'] != true && !presentedNotices.contains(item['id']),
        )) {
      WidgetsBinding.instance.addPostFrameCallback((_) => showNotices());
    }
    return PopScope(
      canPop: !admin && !unlocking && !timedOut,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && (admin || unlocking)) lock();
      },
      child: Scaffold(
        backgroundColor: childHome ? kidPaper : paper,
        appBar: AppBar(
          backgroundColor: childHome ? kidPaper : paper,
          titleSpacing: 0,
          toolbarHeight: 64,
          title: Padding(
            padding: EdgeInsets.only(left: edge, right: 12),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (childHome)
                    const Icon(
                      Icons.auto_awesome_rounded,
                      size: 29,
                      color: Color(0xffed9222),
                    )
                  else
                    const FamilyShield(),
                  const SizedBox(width: 8),
                  Text(
                    childHome ? 'Mon espace' : appName,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      letterSpacing: -.6,
                      fontSize: 22,
                      color: ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (admin && parent && family?.approved == true && !familyMissing)
              IconButton(
                onPressed: busy ? null : showFamilyCode,
                tooltip: 'Afficher le QR code Famille',
                icon: const Icon(Icons.qr_code_rounded),
              ),
            if (admin)
              IconButton.filledTonal(
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: indigo,
                ),
                onPressed: lock,
                tooltip: 'Verrouiller',
                icon: const Icon(Icons.lock_outline),
              ),
            if (configured && !login && !admin)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: (width - 2 * edge) * .54),
                child: TextButton.icon(
                  onPressed: () => setState(() => unlocking = true),
                  style: TextButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: ink,
                    side: const BorderSide(color: Color(0xffeae3db)),
                    textStyle: const TextStyle(
                      fontFamily: 'Nunito',
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                  ),
                  icon: const Icon(Icons.lock_outline_rounded, size: 16),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Espace parent'),
                  ),
                ),
              ),
            SizedBox(width: admin ? edge - 4 : edge),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(3),
            child: SizedBox(
              height: 3,
              child: busy ? const LinearProgressIndicator() : null,
            ),
          ),
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: pageWidth),
              child: AbsorbPointer(
                absorbing: busy && (!timedOut || login),
                child: problem != null && !timedOut
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(22),
                            child: Text(problem),
                          ),
                          TextButton(
                            onPressed: load,
                            child: const Text('Réessayer'),
                          ),
                        ],
                      )
                    : state == null
                    ? const Center(child: CircularProgressIndicator())
                    : pageList(gutter),
              ),
            ),
          ),
        ),
        bottomNavigationBar: !admin || setupPending
            ? null
            : Container(
                padding: EdgeInsets.symmetric(horizontal: outside),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xffe0e4f0))),
                ),
                child: NavigationBar(
                  selectedIndex: tab,
                  onDestinationSelected: (i) {
                    if (busy && !parent) return;
                    setState(() => tab = i);
                    if (i == 0 && (parent || ios) && online) {
                      execute('sync');
                    }
                    if (i == 1 && !parent && owner) execute('apps');
                    if (i == 2 && (owner || canCheckUpdates)) load();
                  },
                  destinations: [
                    NavigationDestination(
                      icon: Badge.count(
                        count: requests
                            .where((r) => requestStatus(r) == 'pending')
                            .length,
                        isLabelVisible: requests.any(
                          (r) => requestStatus(r) == 'pending',
                        ),
                        child: const Icon(Icons.inbox_outlined),
                      ),
                      label: 'Demandes',
                    ),
                    NavigationDestination(
                      icon: Icon(
                        parent ? Icons.devices_outlined : Icons.apps_rounded,
                      ),
                      label: parent ? 'Téléphones' : 'Applications',
                    ),
                    const NavigationDestination(
                      icon: Icon(Icons.tune_rounded),
                      label: 'Réglages',
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
