import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'child_dashboard.dart';
import 'child_plan.dart';
import 'child_messages.dart';
import 'child_profiles.dart';
import 'components.dart';
import 'device_access.dart';
import 'device_maintenance.dart';
import 'factory_reset.dart';
import 'family.dart';
import 'family_dialogs.dart';
import 'family_requests.dart';
import 'kid_art.dart';
import 'pairing.dart';
import 'play_listing.dart';
import 'punishment.dart';
import 'remote_install.dart';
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
  bool validCount(RowData time, String key) {
    final value = time[key];
    return !time.containsKey(key) || (value is int && value >= 1 && value <= 999);
  }

  if (child['settings']
      case {'protected': final bool protected, 'time': final RowData time}
      when time['minutes'] is int &&
          time['numbers'] is List &&
          time['level'] is int &&
          time['bonus'] is int &&
          validCount(time, 'questionsPerSeries') &&
          validCount(time, 'seriesPerDay') &&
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

enum _HomeTab { requests, children, devices, series, settings }

class _FamilyHomeState extends State<FamilyHome> with WidgetsBindingObserver {
  static const _device = MethodChannel('org.familly.mdm/control');
  static const _console = MethodChannel('org.familly.mdm/parent');
  bool familyConsole = false;
  FamilyAccount? childMembership;
  MethodChannel get channel => familyConsole ? _console : _device;
  bool get consoleAvailable =>
      admin && !setupPending && state?['familyConsoleAvailable'] == true;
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
  _HomeTab tab = _HomeTab.requests;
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
  Timer? timeListener;
  FamilyRoster? watchedRoster;
  FamilyTime? liveTime;
  bool timeDisconnected = false;
  FamilyAccount? family;
  bool familyReading = false;
  bool familyLoaded = false;
  bool familyRefreshing = false;
  FamilyError? familyError;
  void familySetState(VoidCallback change) => setState(change);
  final subscriptions = <String, Timer>{};
  // Keep the pending invitation ID across a lock, separate for each account.
  // SharedScreen itself discards all frames when its route closes.
  final screenRequests = <(bool, String), ScreenRequest>{};
  int get syncSeconds => state?['syncSeconds'] as int? ?? 5;
  bool get ios => state?['ios'] == true;
  bool get parent => state?['parent'] == true;
  bool get parentOnly => state?['parentOnly'] == true;
  String get appName => parentOnly ? 'Familly Parent' : 'Familly MDM';
  bool get admin => state?['admin'] == true;
  bool get owner => !ios && state?['owner'] == true;
  bool get guarded => state?['guarded'] == true;
  bool get managedPlay => !parent && !ios && state?['managedPlay'] == true;
  bool get canRequestPlay => !ios && !parent && (guarded || !owner);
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

  bool get needsProfile => !admin && time?['needsProfile'] == true;
  bool get timedOut => !admin && time?['locked'] == true;
  bool get waitingForCredit =>
      !needsProfile &&
      time?['accessBlocked'] != true &&
      (time?['checkingTime'] == true || time?['waitingForTime'] == true);
  bool get online =>
      !timedOut &&
      state?['relay'] == true &&
      (parent ? admin && children.isNotEmpty : linked);
  List<RowData> get children => rows(state?['children']);
  List<RowData> get managedChildren =>
      children.where((d) => d['platform'] != 'ios').toList();
  List<RowData> get timeDevices =>
      managedChildren.where((d) => d['managedPlay'] != true).toList();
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
    _device.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (familyConsole) return;
      if (call.method == 'requestsChanged') {
        await load();
        return;
      }
      if (call.method == 'uninstallFinished') {
        if (!admin || parent || !owner) return;
        if (call.arguments == true) {
          setState(() => apps = null);
          notify('Application désinstallée.');
          if (!busy) await execute('apps');
        } else {
          notify('Android a refusé la désinstallation.');
        }
        return;
      }
      if (call.method == 'openRequests') {
        if (parent && admin) {
          setState(() => tab = _HomeTab.requests);
          if (online) await execute('sync');
        }
        return;
      }
      if (call.method != 'timeChanged' || state == null) return;
      final before = timedOut;
      final wasWaiting = needsProfile;
      final wasChecking = waitingForCredit;
      final wasUnlocking = unlocking;
      setState(() {
        state = {...state!, 'time': call.arguments};
        if (!tabs.contains(tab)) tab = _HomeTab.requests;
        // Returning a shared reservation while typing can temporarily lock
        // the device. Keep the form and the text the parent already entered.
        if (timedOut && (!before || wasChecking) && !waitingForCredit) {
          unlocking = false;
        }
      });
      if (wasUnlocking && !unlocking) await reportParentLogin();
      if (!mounted) return;
      // The inbox is also available on the locked screen. Keep a message
      // readable if the daily allowance runs out while it is open.
      if (needsProfile && !wasWaiting || timedOut && !before && !showingNotices) {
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
    _device.setMethodCallHandler(null);
    refresh?.cancel();
    session?.cancel();
    recovery?.cancel();
    familyTimer?.cancel();
    stopLiveTime();
    stopSubscriptions();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState status) {
    if (status != AppLifecycleState.resumed) {
      stopLiveTime();
      stopSubscriptions();
    }
    if (status == AppLifecycleState.paused ||
        status == AppLifecycleState.hidden) {
      if (admin && parent && !familyConsole) {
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
        if (login) unawaited(reportParentLogin());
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
        familyConsole ||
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
    stopLiveTime();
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
      childMembership = null;
      if (familyConsole) {
        familyConsole = false;
        state = null;
      }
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
      tab = _HomeTab.requests;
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
    listenForTime();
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

  Future<void> reportParentLogin() async {
    if (time == null) return;
    await _device.invokeMethod<void>('parentLogin', login);
  }

  Future<void> lock() async {
    conceal();
    await _device.invokeMethod<void>('lock');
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
      if (!admin && !familyConsole && result['admin'] == true &&
          result['familyConsoleEnrolled'] == true &&
          result['familySetupPending'] != true) {
        familyConsole = true;
        await load();
        return;
      }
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
      final wasLogin = login;
      setState(() {
        if (parent != (result['parent'] == true)) tab = _HomeTab.requests;
        state = result;
        if (opening && admin) {
          if (parent && children.isEmpty && requests.isEmpty) {
            tab = _HomeTab.devices;
          } else if (!parent &&
              (family?.waiting == true || family?.denied == true)) {
            tab = _HomeTab.settings;
          } else if (!parent &&
              (time?['locked'] == true || time?['needsProfile'] == true)) {
            tab = _HomeTab.children;
          }
        }
        if (!tabs.contains(tab)) tab = _HomeTab.requests;
        failure = null;
        if (configured || owner) setupParent = null;
        if (admin) unlocking = false;
      });
      if (!wasLogin && login) unawaited(reportParentLogin());
      if (result['playShare'] case final String name
          when name.isNotEmpty && childHome && canRequestPlay && !timedOut) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (active(started) && state?['playShare'] == name) {
            unawaited(requestPlay(shared: name));
          }
        });
      }
      if (admin && (opening || policyChanged || session == null)) {
        if (policyChanged) activityID++;
        if (familyConsole) {
          // Changing the view must not extend the child's local admin session.
          armSession(Duration(milliseconds: result['adminRemainingMs'] as int? ?? 120000));
        } else if (parent && !parentAutoLock) {
          session?.cancel();
          session = null;
        } else if (parent) {
          final ms = result['parentIdleMs'] as int?;
          armSession(Duration(milliseconds: ms ?? parentIdle.inMilliseconds));
        } else {
          armSession(Duration(milliseconds: result['adminRemainingMs'] as int? ?? 120000));
        }
      }
      if (readLocalFamily && family != null) unawaited(refreshFamily());
      if (!mounted || epoch != started) return;
      listenForRequests();
      refresh?.cancel();
      if ((sharing || screenInvite != null) &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        refresh = Timer(const Duration(seconds: 1), load);
      }
    } on MissingPluginException {
      if (mounted && started == epoch) {
        setState(() => failure = 'Familly MDM nécessite Android ou iOS.');
      }
    } on PlatformException catch (e) {
      if (active(started) && familyConsole) {
        await lock();
        return;
      }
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
    // The Android consent dialog may temporarily cover the activity.
    bool current() =>
        mounted && (started == epoch || method == 'startScreenShare');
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
        armSession(parent && !familyConsole ? parentIdle : const Duration(minutes: 2));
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
          'applied' => 'Google a accepté la règle. L’enfant peut installer l’application dans le Play Store après synchronisation.',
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
      if (method == 'setProfiles') notify('Profils enregistrés.');
      if (method == 'setChildProfiles') {
        notify(
          'Profils envoyés. La liste sera actualisée après confirmation de l’appareil.',
        );
      }
      if (method == 'setTime') {
        notify(
          tab == _HomeTab.series
              ? 'Séries enregistrées.'
              : 'Temps d’écran enregistré.',
        );
      }
      if (method == 'resetTime') notify('Compteur réinitialisé.');
      if (method == 'resetChildTime') {
        notify(
          'Demande envoyée. Le compteur sera réinitialisé à la synchronisation.',
        );
      }
      if (method == 'installChildApp') {
        notify('Commande envoyée. Vérifiez la liste des applications après synchronisation.');
      }
      if (method == 'uninstallChildApp') {
        notify('Commande de désinstallation envoyée.');
      }
      if (method == 'restoreAccess') notify(result as String);
      if (method == 'factoryReset') {
        notify('Réinitialisation demandée à Android.');
      }
      if (method == 'childMaintenance') {
        notify('Commande envoyée. L’appareil doit se connecter dans les 15 minutes pour la recevoir.');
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
      if (method == 'answerExercise') {
        if (result is String) {
          notify(result);
        } else if (mounted) {
          ScaffoldMessenger.of(context).clearSnackBars();
        }
      }
      if (method == 'requestAppStore' || method == 'requestPlay') {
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
        'setProfiles',
        'suspend',
        'setChildApp',
        'uninstallChildApp',
        'setChildSettings',
      ].contains(method)) {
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

  Future<void> manageProfiles([RowData? device]) async {
    if (!admin || busy) return;
    final started = epoch;
    bool current() => active(started) && admin && parent == (device != null);
    final id = device?['channel'] as String?;
    if (id != null && roster?.devices.containsKey(id) == true) {
      return assignProfiles(id);
    }
    RowData? profiles;
    List<RowData> inventory;
    int minutes;
    if (device == null) {
      await execute('apps');
      if (!current() || time == null || apps == null) return;
      profiles = time!['profiles'] as RowData?;
      inventory = apps!;
      minutes = time!['minutes'] as int;
    } else {
      if (!online) {
        return notify('Configurez le relais familial sur les deux appareils.');
      }
      try {
        await syncChannel(id!, current);
      } on PlatformException catch (error) {
        if (current()) notify(error.message ?? 'Synchronisation impossible.');
        return;
      }
      if (!current() || !online) return;
      final child = children.where((d) => d['channel'] == id).firstOrNull;
      if (child == null) return;
      profiles = (child['settings'] as RowData?)?['profiles'] as RowData?;
      inventory = rows(child['apps']);
      minutes = _childSettings(child)?.time['minutes'] as int? ?? 30;
    }
    if (profiles == null) {
      notify('Profils indisponibles. Vérifiez la mise à jour et la synchronisation de l’Android géré.');
      return;
    }
    if (profiles['familyManaged'] == true) {
      return notify(
        'Gérez ces profils dans l’onglet Enfants sur le téléphone parent.',
      );
    }
    final revision = profiles['revision'] as String;
    if (!mounted) return;
    final updated = await showDialog<List<RowData>>(
      context: context,
      builder: (_) => ProfileEditor(
        profiles: profiles!,
        apps: inventory,
        minutes: minutes,
        device: device?['name'] as String?,
      ),
    );
    if (updated == null || !current()) return;
    if (id == null) {
      await execute('setProfiles', {'revision': revision, 'children': updated});
    } else if (online && children.any((d) => d['channel'] == id)) {
      await execute('setChildProfiles', {
        'channel': id,
        'profiles': remoteProfiles(revision, updated),
      });
    }
  }

  Widget get profilesOption => option(
    'Profils enfants',
    Icons.group_outlined,
    manageProfiles,
    'Codes, temps et applications pour chaque enfant.',
  );

  Widget get closeProfile => OutlinedButton.icon(
    onPressed: busy ? null : () => execute('closeProfile'),
    icon: const Icon(Icons.lock_outline_rounded),
    label: const Text('Fermer mon profil'),
  );

  Widget resetTimeButton(RowData profiles, int minutes, {RowData? device}) {
    final children = rows(profiles['children']);
    return TextButton.icon(
      icon: const Icon(Icons.restart_alt_rounded),
      label: Text(
        children.isEmpty
            ? 'Réinitialiser le compteur'
            : 'Réinitialiser le compteur d’un profil',
      ),
      onPressed: () async {
        if (!admin || busy || parent != (device != null)) return;
        if (device != null && !online) {
          notify('Configurez le relais familial sur les deux appareils.');
          return;
        }
        final started = epoch;
        final slot = await showDialog<int>(
          context: context,
          builder: (_) => ResetTimeDialog(
            profiles: children,
            minutes: minutes,
            device: device?['name'] as String?,
          ),
        );
        if (slot == null || !active(started) || !admin || busy) return;
        final id = device?['channel'];
        if (device != null &&
            (!online || !managedChildren.any((d) => d['channel'] == id))) {
          return;
        }
        await execute(device == null ? 'resetTime' : 'resetChildTime', {
          if (device != null) 'channel': id,
          'revision': profiles['revision'],
          'slot': slot,
        });
      },
    );
  }

  Widget get localTimeReset {
    final current = time!;
    if ((current['profiles'] as RowData?)?['familyManaged'] == true ||
        (current['shared'] == true && current['needsProfile'] != true)) {
      return const Text(
        'Pour réinitialiser le temps partagé, ouvrez l’onglet Enfants sur le téléphone du parent.',
      );
    }
    if (current['profiles'] case final RowData profiles
        when current['renewAt'] != 0 || current['needsProfile'] == true) {
      return resetTimeButton(profiles, current['minutes'] as int);
    }
    return const SizedBox.shrink();
  }

  Future<void> configureTime({bool series = false}) async {
    final started = epoch;
    final values = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => series ? SeriesSettings(time!) : TimeSettings(time!),
    );
    if (values == null || !active(started) || !admin || parent || time == null) {
      return;
    }
    await execute('setTime', timeSettingsWith(time!, values));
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
    final store = appStore ? 'l’App Store' : 'Google Play';
    final syncApps = play && managed < targets.length &&
        roster?.assignments[item['channel']] != null;
    final install = syncApps
        ? 'Après la première installation dans Google Play, les autres Android entièrement gérés de cet enfant installeront automatiquement l’application si elle est compatible. Cela inclut les appareils ajoutés plus tard.'
        : 'L’enfant devra ouvrir la fiche et confirmer l’installation dans $store${grouped ? ' sur chaque appareil' : ''}.';
    final action = approve ? 'Autoriser' : 'Refuser';
    final choice = await prompt(
      Prompt(
        approve ? 'Autoriser cette application ?' : 'Refuser la demande ?',
        "$devices${item['label']}\n${item['packageName']}\n\n"
        "${approve ? install : 'La demande sera clôturée sans installation.'}"
        "${approve && managed > 0 ? '\n\nSur les appareils inscrits, le relais transmettra l’identifiant de l’application à Google.' : ''}"
        "${approve && play && managed < targets.length ? '\n\nSur les Android gérés par Familly, les boutiques pourront installer des applications pendant cinq minutes au maximum à l’ouverture de la fiche.' : ''}",
        const [],
        action: grouped ? '$action sur ${targets.length} appareils' : action,
      ),
    );
    if (choice == null || !active(started) || !admin || busy) return;
    if (grouped) {
      final failed = <String>[];
      setState(() => busy = true);
      try {
        await refreshFamily();
        if (!active(started) || !admin) return;
        if (familyError != null ||
            familyRefreshing ||
            roster?.version != version) {
          notify(
            'Vérifiez les appareils de cet enfant et réessayez après synchronisation.',
          );
          return;
        }
        RowData? approved;
        for (final request in batch) {
          if (!active(started) || !admin) return;
          // Never extend a conflicting first decision to other devices.
          if (approve && request != item && approved == null) {
            failed.add(request['child'].toString());
            continue;
          }
          try {
            await channel.invokeMethod<Object?>('respond', {
              'channel': request['channel'],
              'id': request['id'],
              'approve': approve,
            });
            if (approve) approved ??= request;
          } on PlatformException {
            failed.add(request['child'].toString());
          }
        }
        // Never propagate an unconfirmed decision (e.g. another parent refused).
        for (final peer in peers) {
          if (!active(started) || !admin) return;
          try {
            if (approved != null) {
              await channel.invokeMethod<void>('shareApproval', {
                'channel': peer,
                'from': approved['channel'],
                'id': approved['id'],
                'managed': managedPeers.contains(peer),
              });
              continue;
            }
          } on PlatformException {
            // Report the affected device and continue with the other peers.
          }
          failed.add(roster?.names[peer] ?? 'Appareil');
        }
        if (active(started)) {
          notify(
            failed.isEmpty
                ? 'Décision envoyée aux ${targets.length} appareils.'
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
      });
    }
  }

  Future<void> importMessage() async {
    final values = await prompt(
      Prompt(
        parent ? 'Recevoir une demande' : 'Recevoir une réponse',
        parent
            ? 'Collez le message chiffré envoyé par l’enfant.'
            : 'Colle la réponse chiffrée du parent.',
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

  Future<void> uninstallChildApp(RowData? child, RowData app) async {
    final started = epoch;
    final values = await prompt(
      Prompt(
        child == null
            ? 'Désinstaller de cet appareil ?'
            : 'Désinstaller cette application à distance ?',
        child == null
            ? '${app['label']}\n${app['packageName']}\n\n'
                'Android supprimera cette application et ses données pour tous les profils de cet appareil. '
                'Une réinstallation nécessitera un nouvel accord.'
            : '${child['name']}\n\n${app['label']}\n${app['packageName']}\n\n'
            'À sa prochaine synchronisation, cet appareil supprimera l’application et ses données. '
            'L’application restera installée sur les autres appareils. '
            'Toute réinstallation nécessitera un nouvel accord.',
        const [],
        action: 'Désinstaller',
      ),
    );
    if (values == null || !active(started) || !admin) return;
    if (child == null) {
      await execute('uninstallApp', {'packageName': app['packageName']});
      return;
    }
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

  Future<void> maintainChild(RowData child, String action) async {
    if (!admin || !parent || !online || busy) return;
    final started = epoch;
    final id = child['channel'] as String;
    final name = child['name'] as String;
    if (action == 'history' || action == 'update') {
      final clear = action == 'history';
      final confirmed = await prompt(Prompt(
        clear ? 'Effacer l’historique de « $name » ?' : 'Mettre à jour « $name » ?',
        clear
            ? 'Seules les demandes terminées sur cet appareil seront effacées. Les demandes en attente et les autres appareils seront conservés.'
            : 'Familly MDM recherchera et installera sa dernière mise à jour signée sur cet Android.',
        [],
        action: clear ? 'Effacer' : 'Mettre à jour',
      ));
      if (confirmed == null || !active(started)) return;
    }
    if (!children.any((d) => d['channel'] == id && d['name'] == name)) return;
    await execute('childMaintenance', {'channel': id, 'action': action});
  }

  Future<void> manageChildTime(RowData child, {bool series = false}) async {
    final started = epoch;
    bool current() => active(started) && admin && parent && online && !busy;
    final settings = await loadChildSettings(child);
    if (settings == null || !mounted || !current()) return;
    final values = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) =>
          series ? SeriesSettings(settings.time) : TimeSettings(settings.time),
    );
    if (values == null || !mounted || !current()) return;
    final targets = await showDialog<List<String>>(
      context: context,
      builder: (_) => DevicePicker(
        devices: timeDevices,
        title: 'Appliquer à quels téléphones ?',
        showAccess: false,
        description: series
            ? 'Le niveau et les séries seront appliqués aux appareils cochés.'
            : 'La durée et les numéros autorisés seront appliqués aux appareils cochés.',
        action: 'Appliquer',
        initialChannel: child['channel'] as String,
      ),
    );
    if (targets == null || targets.isEmpty || !current()) return;
    RowData? device(String id) =>
        timeDevices.where((d) => d['channel'] == id).firstOrNull;
    // Load every target before the first write. Each phone keeps its own
    // installation policy and the settings outside the edited section.
    for (final id in targets) {
      final target = device(id);
      if (target == null ||
          await loadChildSettings(target) == null ||
          !current()) {
        return;
      }
    }
    final updates =
        <({String id, String name, Map<String, Object?> settings})>[];
    for (final id in targets) {
      final target = device(id);
      final existing = target == null ? null : _childSettings(target);
      if (target == null || existing == null) {
        return notify('Les appareils ont changé. Vérifiez la sélection.');
      }
      updates.add((
        id: id,
        name: target['name'] as String,
        settings: {
          ...timeSettingsWith(existing.time, values),
          'protected': existing.protected,
        },
      ));
    }
    // Queue every distinct profile before triggering a single mailbox sync.
    setState(() => busy = true);
    final failed = <String>[];
    try {
      for (final (:id, :name, :settings) in updates) {
        if (!active(started) || !admin || !parent || !online) return;
        if (device(id)?['name'] != name) {
          failed.add(name);
          continue;
        }
        try {
          await channel.invokeMethod<void>('setChildSettings', {
            'channels': [id],
            'settings': settings,
          });
        } on PlatformException catch (error) {
          if (targets.length == 1) {
            if (active(started)) {
              notify(error.message ?? 'Modification impossible.');
            }
            return;
          }
          failed.add(name);
        }
      }
      if (!active(started)) return;
      notify(
        failed.isNotEmpty
            ? 'Envoi impossible sur ${failed.join(', ')}.'
            : series
            ? 'Séries enregistrées.'
            : 'Temps d’écran enregistré.',
      );
      await load();
      if (active(started) && online) unawaited(syncParent(null));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        listenForRequests();
      }
    }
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
    await execute('setChildSettings', {
      'channels': [child['channel']],
      'settings': {
        ...timeSettingsWith(settings.time, const {}),
        'protected': active,
      },
    });
  }

  // On iOS the scanner requests access when the preview opens.
  Future<bool> Function()? get requestCamera => ios
      ? null
      : () async =>
            await _device.invokeMethod<bool>('requestPairCamera') == true;

  Future<void> addChild() async {
    final started = epoch;
    final values = await showDialog<({String name, String code})>(
      context: context,
      builder: (_) => PairChildDialog(requestCamera: requestCamera),
    );
    if (values != null && mounted && admin && started == epoch) {
      await execute('addChild', {'name': values.name, 'code': values.code});
      if (active(started) && admin && parent && children.isNotEmpty) {
        setState(() => tab = _HomeTab.requests);
        if (!ios && !familyConsole) await push(true);
      }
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

  bool choosingPlay = false;

  Future<void> requestPlay({String? shared}) async {
    if (choosingPlay || !childHome || !canRequestPlay || timedOut) return;
    choosingPlay = true;
    final started = epoch;
    try {
      final String? name;
      if (shared != null) {
        name = shared;
        await channel.invokeMethod<void>('consumePlayShare', {
          'packageName': shared,
        });
        if (!active(started) || !childHome || !canRequestPlay || timedOut) {
          return;
        }
        if (!managedPlay &&
            await prompt(
                  Prompt(
                    'Demander cette application ?',
                    'Fiche Google Play partagée\n$shared',
                    const [],
                    action: 'Demander à mon parent',
                  ),
                ) ==
                null) {
          return;
        }
      } else {
        final values = await prompt(
          Prompt(
            'Lien Google Play',
            'Dans le Play Store, touche Partager puis Copier le lien.',
            const ['Lien de la fiche'],
            allowPaste: true,
            action: managedPlay ? 'Continuer' : 'Demander à mon parent',
          ),
        );
        if (values == null || !active(started)) return;
        name = playPackage(values.first.trim());
        if (name == null) {
          notify('Ce lien ne correspond pas à une fiche Google Play.');
          return;
        }
      }
      if (active(started) && childHome && canRequestPlay && !timedOut) {
        await submitPlay(name);
      }
    } on PlatformException catch (error) {
      if (active(started)) notify(error.message ?? 'Fiche indisponible.');
    } finally {
      choosingPlay = false;
    }
  }

  Future<void> submitPlay(String name) async {
    final managed = managedPlay;
    if (managed) {
      final started = epoch;
      final result = await prompt(
        Prompt(
          'Envoyer la demande ?',
          '$name\n\nAvec l’accord de ton parent, le relais transmettra l’identifiant de l’application à Google. Tu pourras ensuite l’installer dans le Play Store sur chacun de tes appareils compatibles.',
          const [],
          action: 'Demander',
        ),
      );
      if (result == null ||
          !active(started) ||
          !childHome ||
          !managedPlay ||
          timedOut ||
          !canRequestPlay) {
        return;
      }
    }
    await execute('requestPlay', {
      'packageName': name,
      if (managed) 'managedConsent': true,
    });
  }

  Future<void> configurePlayClicks(bool active) async {
    if (active &&
        await prompt(
              const Prompt(
                'Demandes depuis le Play Store',
                'Avec votre accord, le service d’accessibilité de Familly lit uniquement les libellés et les liens des clics dans le Play Store. '
                    'Quand l’enfant touche « Installer », vous recevez sa demande. Si Google Play ne fournit pas l’identifiant, vous recevez une alerte. L’enfant peut alors partager la fiche avec Familly MDM pour que vous puissiez donner votre accord.\n\n'
                    'Pour activer ce raccourci, autorisez « Familly MDM · Demandes Play Store » dans Accessibilité. Vous pouvez le désactiver à tout moment.',
                [],
                action: 'Accepter et continuer',
              ),
            ) ==
            null) {
      return;
    }
    if (mounted && admin) await execute('playClicks', {'active': active});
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
            status == 'withdrawn')) {
      if (item['playAction'] == 'renew' && childHome && canRequestPlay) {
        return () => submitPlay(item['packageName'] as String);
      }
      if (status != 'withdrawn' &&
          const {'open', 'check'}.contains(item['playAction'])) {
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
    final request = screenRequests.putIfAbsent(
      (familyConsole, device),
      ScreenRequest.new,
    );
    final viewer = channel;
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => SharedScreen(
          name: child['name'] as String,
          request: request,
          invite: () async => (await viewer.invokeMethod<String>(
            'inviteScreen',
            {'channel': device},
          ))!,
          readReply: (id) => viewer.invokeMethod<bool>('screenReply', {
            'channel': device,
            'id': id,
          }),
          readFrame: (previous) => viewer.invokeMapMethod<Object?, Object?>(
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
        needsProfile ||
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
    final waiting = requests
        .where((r) => requestStatus(r) == 'pending')
        .toList();
    final batches = groupRequests(
      waiting,
      parent && online ? roster?.assignments ?? {} : {},
      roster?.platforms ?? {},
    );
    final ready = [
      if (childHome && !timedOut && canRequestPlay)
        for (final item in requests)
          if (item['source'] == 'play' &&
              const {'approved', 'installed'}.contains(requestStatus(item)) &&
              item['playAction'] == 'open')
            item,
    ];
    final history = requests.where(
      (r) => requestStatus(r) != 'pending' && !ready.contains(r),
    );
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
          onNotifications: familyConsole
              ? null
              : state!['pushEnabled'] == true
              ? () => setState(() => tab = _HomeTab.settings)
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
              ? 'Après l’accord de ton parent, ouvre la fiche et touche « Installer » dans le Play Store.'
              : 'Un parent doit associer ce téléphone et configurer le relais familial.',
          icon: Icons.shop_outlined,
          warning: !online,
        )
      else if (admin && time == null)
        status,
      if (parent || time == null || managedPlay) space,
      if (time?['warning'] case final String warning
          when warning.isNotEmpty) ...[
        BannerPanel('Protection incomplète', warning, warning: true),
        space,
      ],
      if (childHome && time != null)
        RemainingTime(time!, paused: false, guarded: guarded),
      if (childHome && time?['profileName'] != null) ...[closeProfile, space],
      if (ready.isNotEmpty) ...[
        const SectionTitle('Applications autorisées'),
        for (final item in ready)
          AppRequest(
            item,
            key: ValueKey(item['id']),
            openPlay: playListing(item),
          ),
      ],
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
      if (parent &&
          admin &&
          (familyMissing || family?.pending.isNotEmpty == true))
        option(
          familyMissing
              ? 'Famille à restaurer'
              : 'Appareils à valider · ${family!.pending.length}',
          Icons.family_restroom_rounded,
          () => setState(() => tab = _HomeTab.devices),
          familyMissing
              ? familyError!.message
              : 'Vérifiez les nouveaux téléphones.',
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
        if (canRequestPlay)
          KidTile(
            title: 'Demander sur Google Play',
            icon: Icons.shop_rounded,
            color: KidTileColor.lagoon,
            onTap: () => execute('browsePlay'),
            detail: state?['directPlay'] == true
                ? 'Touche « Installer » dans le Play Store pour prévenir ton parent.'
                : 'Sur la fiche, touche Partager puis Familly MDM.',
          ),
        if (ios)
          KidTile(
            title: 'Demander une application',
            icon: Icons.extension_rounded,
            color: KidTileColor.violet,
            onTap: requestAppStore,
            detail: 'Colle le lien de l’appli depuis l’App Store.',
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
      if (childHome && canRequestPlay)
        TextButton.icon(
          onPressed: requestPlay,
          icon: const Icon(Icons.link_rounded),
          label: const Text('J’ai déjà le lien Google Play'),
        ),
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
          share:
              parent &&
                  !online &&
                  !managedPlayRequest(item) &&
                  item['answer'] != null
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

  Widget pendingCard(List<RowData> batch) {
    final item = batch.first;
    final child = roster?.childOf(item['channel'] as String);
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
      openPlay: playListing(item),
      limited: !parent && !guarded && !ios,
      decide: admin && (parent || !managedPlayRequest(item))
          ? (approve) => decide(batch, approve)
          : null,
      share: !parent && linked && !online && !managedPlayRequest(item)
          ? () => execute('request', {'id': item['id']})
          : null,
    );
  }

  List<Widget> get devices => [
    ...familyPanels,
    if (children.isNotEmpty || family == null)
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
                                'Sans profil',
                            style: const TextStyle(
                              color: forest,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (children.length > 1 && online)
                    IconButton(
                      key: ValueKey(('message', child['channel'] as String)),
                      tooltip: 'Écrire à ${child['name']}',
                      onPressed: () =>
                          composeMessage(child['channel'] as String),
                      icon: const Icon(Icons.chat_bubble_outline_rounded),
                    ),
                  IconButton(
                    tooltip: 'Retirer',
                    onPressed: () => remove(child['channel'] as String),
                    icon: const Icon(Icons.link_off_rounded),
                  ),
                ],
              ),
              space,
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
                if (child['managedPlay'] != true)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Temps d’écran'),
                    subtitle: switch (_childSettings(child)) {
                      _
                          when roster
                                  ?.profilesFor(child['channel'] as String)
                                  .any(roster!.plans.containsKey) ==
                              true =>
                        Text(
                          'Planning commun de ${roster!.childOf(child['channel'] as String)} · Appels et réglages locaux',
                        ),
                      final settings? => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${settings.time['minutes']} min par jour'),
                          if (child['settings'] case {
                            'localTime': final RowData sample,
                          })
                            LocalTimeLabel(sample),
                        ],
                      ),
                      null => const Text('Toucher pour charger les réglages'),
                    },
                    onTap: () => manageChildTime(child),
                    trailing: const Icon(Icons.chevron_right, color: forest),
                  ),
                if (child['settings']
                    case {
                      'profiles': final RowData profiles,
                      'time': {'minutes': final int minutes},
                    }
                    when child['managedPlay'] != true &&
                        profiles['canResetTime'] == true &&
                        roster?.managedProfiles(child['channel'] as String) !=
                            true &&
                        (rows(profiles['children']).isNotEmpty ||
                            roster?.plans[roster
                                    ?.assignments[child['channel']]] ==
                                null))
                  resetTimeButton(profiles, minutes, device: child),
                if (child['managedPlay'] != true &&
                    (roster?.devices.containsKey(child['channel']) == true ||
                        (child['settings'] as RowData?)?['profiles'] != null))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Profils enfants'),
                    subtitle: Text(profileStatus(roster, child)),
                    trailing: const Icon(Icons.group_outlined, color: forest),
                    onTap: () => manageProfiles(child),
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
                if (child['settings'] case {
                  'maintenance': final RowData details,
                  'protected': final bool guarded,
                } when child['managedPlay'] != true && details['version'] is String)
                  DeviceMaintenance(
                    key: ValueKey(('maintenance', child['channel'])),
                    details: details,
                    guarded: guarded,
                    autoUpdates: child['autoUpdates'] != false,
                    onAction: online ? (action) => maintainChild(child, action) : null,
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
                Row(
                  children: [
                    Expanded(child: Text(
                      'Applications installées',
                      style: Theme.of(context).textTheme.titleMedium,
                    )),
                    if (child['managedPlay'] != true)
                      IconButton(
                        tooltip: 'Installer à distance',
                        icon: const Icon(Icons.install_mobile_rounded, color: indigo),
                        onPressed: () => installFor([child], roster?.assignments[child['channel']]),
                      ),
                  ],
                ),
                DeviceApps(
                  key: ValueKey(('apps',child['channel'])),
                  apps: rows(child['apps']),
                  allowed: roster?.appsFor(child['channel'] as String),
                  onBlock: (app, blocked) => execute('setChildApp', {
                    'channel': child['channel'],
                    'packageName': app['packageName'],
                    'blocked': blocked,
                  }),
                  onUninstall: (app) => uninstallChildApp(child, app),
                ),
              ],
            ],
          ),
        ),
      ),
    if (family == null)
      FilledButton.icon(
        onPressed: addChild,
        icon: const Icon(Icons.add),
        label: const Text('Associer un téléphone'),
      ),
  ];

  List<Widget> get installedApps => [
    const SectionTitle('Accès aux applications'),
    if (!owner)
      const Text(
        'La gestion des applications nécessite un Android entièrement géré.',
      )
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
        'Coupez l’accès à une application sans supprimer ses données. Les composants essentiels, la supervision Google, la galerie et l’appareil photo restent accessibles.',
      ),
      space,
      if (apps == null)
        TextButton(
          onPressed: () => execute('apps'),
          child: const Text('Charger les applications'),
        ),
      if (apps?.isEmpty == true)
        const Text('Aucune application à gérer sur ce téléphone.'),
      if (apps?.isNotEmpty == true)
        Panel(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: DeviceApps(
              local: true,
              apps: apps!,
              allowed: null,
              onBlock: (app, blocked) => execute('suspend', {
                'packageName': app['packageName'],
                'blocked': blocked,
              }),
              onUninstall: (app) => uninstallChildApp(null, app),
            ),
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

  List<Widget> get childSettings {
    if (parent) {
      return [
        const SectionTitle('Mes enfants'),
        if (familyMissing)
          option(
            'Restaurer la famille',
            Icons.restore,
            () => setState(() => tab = _HomeTab.devices),
            familyError!.message,
          )
        else if (roster case final r?)
          ...childCards(r),
      ];
    }
    final current = time!;
    final blocked = current['accessBlocked'] == true;
    final expired =
        current['locked'] == true &&
        current['needsProfile'] != true &&
        !blocked &&
        current['shared'] != true;
    return [
      const SectionTitle('Profils et temps d’écran'),
      if (current['needsProfile'] != true)
        RemainingTime(current, paused: true, guarded: guarded),
      localTimeReset,
      if (blocked) ...[
        FilledButton.icon(
          onPressed: () => execute('restoreAccess'),
          icon: const Icon(Icons.lock_open_rounded),
          label: const Text('Rétablir l’accès à ce téléphone'),
        ),
        if (current['remaining'] == 0 && current['shared'] != true) ...[
          const SizedBox(height: 8),
          const Text(
            'Le temps est aussi écoulé. Réinitialisez le compteur ou modifiez le temps d’écran.',
          ),
        ],
        space,
      ],
      option(
        expired ? 'Modifier le temps d’écran' : 'Temps d’écran',
        expired ? Icons.more_time_rounded : Icons.timer_outlined,
        configureTime,
        expired
            ? 'Augmentez « Durée par jour » puis touchez « Enregistrer ». '
                  'La nouvelle limite s’applique chaque jour.'
            : '${current['minutes']} min par jour · Appels autorisés',
      ),
      profilesOption,
      if (current['filter'] != true)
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
    ];
  }

  List<Widget> get seriesSettings => [
    const SectionTitle('Séries d’exercices'),
    if (parent) ...[
      const Text(
        'Choisissez un appareil pour régler le niveau, les questions et le temps gagné.',
      ),
      space,
      for (final device in timeDevices)
        option(
          device['name'] as String,
          Icons.school_outlined,
          () => manageChildTime(device, series: true),
          [
            ?roster?.childOf(device['channel'] as String),
            if (_childSettings(device) case final settings?)
              seriesSummary(settings.time)
            else
              'Toucher pour charger les réglages',
          ].join(' · '),
        ),
    ] else ...[
      option(
        'Niveau et bonus',
        Icons.school_outlined,
        () => configureTime(series: true),
        seriesSummary(time!),
      ),
      if (state?['catalog'] case final RowData catalog when catalog.isNotEmpty)
        ExerciseCatalog(
          catalog,
          onRefresh: busy || pendingChecks.contains('refreshCatalog')
              ? null
              : () => checkUpdates('refreshCatalog'),
        ),
    ],
  ];

  List<Widget> get localDeviceOptions => [
    Panel(
      child: SwitchListTile(
        title: const Text('Contrôler les installations'),
        subtitle: Text(
          state?['debug'] == true ? 'Version de test avec débogage autorisé.' : 'Exige votre accord pour les nouvelles applications et bloque le débogage.',
        ),
        value: guarded,
        onChanged: protection,
      ),
    ),
    Panel(
      child: AutomaticUpdatesTile(
        allowed: state?['autoUpdates'] != false,
        protected: guarded,
        onChanged: (allowed) => execute('autoUpdates', {'allowed': allowed}),
      ),
    ),
    Panel(
      child: Column(
        children: [
          SwitchListTile(
            title: const Text('Demandes depuis le Play Store'),
            subtitle: Text(
              state?['playClicks'] == true
                  ? 'Un clic sur « Installer » permet de demander cette application.'
                  : state?['playConsent'] == true
                  ? 'Service Android inactif. Dans Accessibilité, activez « Familly MDM · Demandes Play Store ».'
                  : 'Permettre à l’enfant de demander une application depuis le Play Store.',
            ),
            value: state?['playConsent'] == true,
            onChanged: configurePlayClicks,
          ),
          if (state?['playConsent'] == true && state?['playClicks'] != true)
            TextButton.icon(
              onPressed: () => execute('playClicks', {'active': true}),
              icon: const Icon(Icons.accessibility_new),
              label: const Text('Ouvrir les réglages d’accessibilité'),
            ),
        ],
      ),
    ),
  ];

  List<Widget> get localDevice => [
    if (time != null) ...[
      const SectionTitle('Ce téléphone'),
      androidSettings,
      option(
        'Compte Google enfant',
        Icons.supervisor_account_outlined,
        connectGoogleChild,
        'Ajouter un compte, reprendre la supervision Family Link ou vérifier les services Google Play.',
      ),
      ...localDeviceOptions,
    ],
    ...installedApps,
  ];

  List<Widget> get settings => [
    if (!parent) ...familyPanels,
    if (canCheckUpdates ||
        family == null &&
            !owner &&
            (!parent || !parentOnly && children.isEmpty))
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
      if (owner && time == null) ...localDeviceOptions,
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
    if (parent && !familyConsole)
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
    if (familyConsole && (family != null || children.isNotEmpty))
      option(
        'Retirer cet accès parent',
        Icons.person_remove_outlined,
        forgetConsole,
        'Supprimer les données parentales de cet appareil et conserver la supervision.',
      ),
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
  ];

  List<_HomeTab> get tabs => [
    _HomeTab.requests,
    if (parent ? roster != null : time != null) _HomeTab.children,
    _HomeTab.devices,
    if (parent ? timeDevices.isNotEmpty : time != null) _HomeTab.series,
    _HomeTab.settings,
  ];

  void selectTab(_HomeTab next) {
    if (busy && !parent) return;
    setState(() => tab = next);
    if (next == _HomeTab.requests && (parent || ios) && online) execute('sync');
    if (next == _HomeTab.devices && !parent && owner && time == null) {
      execute('apps');
    }
    if (next == _HomeTab.settings && (owner || canCheckUpdates)) load();
  }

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
            onPressed: time == null ? () => setState(() => unlocking = false) : lock,
            child: const Text('Annuler'),
          ),
      ];
    }
    if (admin && setupPending) return familyPanels;
    if (timedOut) {
      return [
        if (time?['profileName'] != null) ...[closeProfile, space],
        TimeOut(
          time!,
          unlock: needsProfile ? ProfileUnlock(
            key: ValueKey(epoch),
            onUnlock: busy ? null : (pin) => execute('unlockProfile', {'pin': pin}),
          ) : null,
          onAnswer: busy
              ? null
              : (id, answer) => execute('answerExercise', {'id': id, ...answer}),
          onCall: (number) => phone('call', number),
          onEmergency: () => phone('emergency'),
        ),
        if (!needsProfile && notices.isNotEmpty) noticeHistory,
      ];
    }
    if (!admin) return dashboard;
    return switch (tab) {
      _HomeTab.requests => dashboard,
      _HomeTab.children => childSettings,
      _HomeTab.devices => parent ? devices : localDevice,
      _HomeTab.series => seriesSettings,
      _HomeTab.settings => settings,
    };
  }

  Widget pageList(double gutter) {
    final content = page;
    // A section heading already includes its own space above the title.
    final top = content.firstOrNull is SectionTitle ? 0.0 : 12.0;
    final list = ListView(
      key: ValueKey((
        tab, admin, login, familyConsole, !login && timedOut, !login && needsProfile,
      )),
      padding: EdgeInsets.fromLTRB(gutter, top, gutter, 32),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: content,
    );
    if (!consoleAvailable) return list;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 4),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Ma famille')),
              ButtonSegment(value: false, label: Text('Cet appareil')),
            ],
            selected: {familyConsole},
            showSelectedIcon: false,
            onSelectionChanged: busy ? null : (value) => selectConsole(value.single),
          ),
        ),
        Expanded(child: list),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final problem = failure;
    final navigation = tabs;
    final pendingCount = requests
        .where((r) => requestStatus(r) == 'pending')
        .length;
    final width =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    final gutter = pageGutter(width);
    final outside = width > pageWidth ? (width - pageWidth) / 2 : 0.0;
    final edge = gutter + outside;
    // ModalRoute also rebuilds this page when an unrelated form closes.
    // Wait for that form and any active native operation before presenting a batch.
    if (childHome &&
        !needsProfile &&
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
                    childHome ? (time?['profileName'] as String? ?? 'Mon espace') : appName,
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
                  onPressed: () {
                    setState(() => unlocking = true);
                    unawaited(reportParentLogin());
                  },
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
                  selectedIndex: navigation.indexOf(tab),
                  onDestinationSelected: (i) => selectTab(navigation[i]),
                  destinations: [
                    for (final destination in navigation)
                      switch (destination) {
                        _HomeTab.requests => NavigationDestination(
                          icon: Badge.count(
                            count: pendingCount,
                            isLabelVisible: pendingCount > 0,
                            child: const Icon(Icons.inbox_outlined),
                          ),
                          label: 'Demandes',
                        ),
                        _HomeTab.children => const NavigationDestination(
                          icon: Icon(Icons.face_rounded),
                          label: 'Enfants',
                        ),
                        _HomeTab.devices => NavigationDestination(
                          icon: Icon(
                            parent || time != null
                                ? Icons.devices_outlined
                                : Icons.apps_rounded,
                          ),
                          label: parent
                              ? 'Téléphones'
                              : time != null
                              ? 'Téléphone'
                              : 'Applications',
                        ),
                        _HomeTab.series => const NavigationDestination(
                          icon: Icon(Icons.school_outlined),
                          label: 'Séries',
                        ),
                        _HomeTab.settings => const NavigationDestination(
                          icon: Icon(Icons.tune_rounded),
                          label: 'Réglages',
                        ),
                      },
                  ],
                ),
              ),
      ),
    );
  }
}
