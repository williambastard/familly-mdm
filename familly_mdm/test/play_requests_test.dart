import 'dart:async';

import 'package:familly_mdm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

const _channel = MethodChannel('org.familly.mdm/control');
const _package = 'org.example.dessin';
const _link = 'https://play.google.com/store/apps/details?id=$_package';
const _child = {'channel': _childChannel, 'name': 'Alice'};
const _play = {
  'source': 'play',
  'id': '51edb3c9-6785-4c6c-8136-de6cae83881b',
  'label': 'Google Play',
  'packageName': _package,
  'createdAt': 1798131600000,
  'status': 'pending',
  'channel': _childChannel,
  'child': 'Alice',
};

const _childChannel = 'abcdef0123456789abcdef0123456789';

class _FakeWebViewPlatform extends WebViewPlatform {
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _FakeNavigationDelegate(params);

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _FakeWebViewController(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  ProgressCallback? progress;
  PageEventCallback? pageFinished;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async {
    pageFinished = callback;
  }

  @override
  Future<void> setOnProgress(ProgressCallback callback) async {
    progress = callback;
  }
}

class _FakeWebViewController extends PlatformWebViewController {
  _FakeWebViewController(super.params) : super.implementation();

  _FakeNavigationDelegate? delegate;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {
    delegate = handler as _FakeNavigationDelegate;
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    scheduleMicrotask(() {
      delegate?.progress?.call(100);
      delegate?.pageFinished?.call(params.uri.toString());
    });
  }

  @override
  Future<String?> getTitle() async => 'Fiche Google Play de test';
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

Future<List<MethodCall>> _start(
  WidgetTester tester,
  Map<String, Object> initial, {
  String? playResult,
}) async {
  final state = <String, Object>{
    'admin': false,
    'parent': false,
    'configured': true,
    'owner': true,
    'guarded': true,
    'linked': true,
    'relay': true,
    'server': 'https://mdm.corevault.fr',
    'children': [_child],
    'requests': [],
    ...initial,
  };
  final calls = <MethodCall>[];
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, (call) async {
    if (call.method == 'state') return state;
    calls.add(call);
    switch (call.method) {
      case 'requestPlay':
        state['playShare'] = '';
        if (playResult != null) return playResult;
        state['requests'] = [_play];
      case 'openApkCombo':
        state['playShare'] = '';
        state['apkCombo'] = _package;
      case 'dismissPlay':
        state['apkCombo'] = '';
      case 'unlock':
        state['admin'] = true;
      case 'respond':
        return 'message';
      case 'pick':
        state['playShare'] = '';
        state['apkCombo'] = '';
        return true;
      case 'enablePush':
        state['pushEnabled'] = true;
        state['pushStatus'] = 'Inscription réussie';
      case 'disablePush':
        state['pushEnabled'] = false;
        state['pushStatus'] = 'Notifications désactivées.';
      case 'requestPushPermission':
        return true;
      case 'sync':
      case 'openPlay':
      case 'playClicks':
        break;
      default:
        fail('Méthode inattendue ${call.method}');
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  await tester.pumpWidget(const FamilyApp());
  await tester.pumpAndSettle();
  return calls;
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => WebViewPlatform.instance = _FakeWebViewPlatform());

  testWidgets('Un partage Android attend confirmation puis envoie la demande', (
    tester,
  ) async {
    final calls = await _start(tester, {'playShare': _package});
    expect(calls, isEmpty);
    expect(find.text(_package), findsOneWidget);
    await _tap(tester, 'Demander cette application');
    expect(calls.map((c) => c.method), ['requestPlay', 'sync']);
    expect(calls.first.arguments, {'link': _link});
    expect(find.text('Autoriser'), findsNothing);
    expect(find.text('Demander cette application'), findsNothing);
  });

  for (final ready in [true, false]) {
    testWidgets(
      'Supervision Google sans demande au relais (disponible $ready)',
      (tester) async {
        final calls = await _start(tester, {
          'playShare': 'com.google.android.gms.supervision',
        }, playResult: ready ? 'supervisionReady' : 'supervisionApproved');
        await _tap(tester, 'Demander cette application');
        expect(calls.map((c) => c.method), ['requestPlay']);
        expect(
          find.textContaining(
            ready ? 'déjà disponible' : 'Family Link est autorisé',
          ),
          findsOneWidget,
        );
        expect(find.text('Demander cette application'), findsNothing);
      },
    );
  }

  testWidgets('Le collage d’une fiche reste possible sans relais', (
    tester,
  ) async {
    final calls = await _start(tester, {'relay': false, 'server': ''});
    await _tap(tester, 'Demander sur Google Play');
    await tester.enterText(find.byType(TextField), _link);
    await _tap(tester, 'Demander');
    expect(calls.single.method, 'requestPlay');
    expect(calls.single.arguments, {'link': _link});
  });

  testWidgets('Un accord Play retiré exige une nouvelle demande', (
    tester,
  ) async {
    final calls = await _start(tester, {
      'requests': [
        {
          'id': 'ancienne-demande',
          'source': 'play',
          'packageName': _package,
          'status': 'withdrawn',
          'playAction': 'renew',
          'archiveAction': 'install',
        },
      ],
    });
    await tester.scrollUntilVisible(find.text('Redemander l’accord'), 200);
    expect(find.text('Accord retiré'), findsOneWidget);
    expect(find.text('Installer'), findsNothing);
    await _tap(tester, 'Redemander l’accord');
    expect(calls.map((c) => c.method), ['requestPlay', 'sync']);
    expect(calls.first.arguments, {'link': _link});
  });

  testWidgets('Un APK retiré doit être sélectionné de nouveau', (tester) async {
    final calls = await _start(tester, {
      'requests': [
        {
          'id': 'ancien-apk',
          'packageName': _package,
          'status': 'installed',
          'withdrawn': 'true',
          'archiveAction': 'pick',
        },
      ],
    });
    const action = 'Choisir un nouveau fichier APK';
    await tester.scrollUntilVisible(find.text(action), 200);
    expect(find.text('Accord retiré'), findsOneWidget);
    expect(find.text('Installer'), findsNothing);
    await _tap(tester, action);
    expect(calls.map((c) => c.method), ['pick', 'sync']);
    expect(calls.first.arguments, {'packageName': _package});
  });

  testWidgets('La suppression de la sauvegarde laisse l’application en place', (
    tester,
  ) async {
    const message = 'L’application reste installée sur cet appareil.';
    final calls = await _start(tester, {
      'requests': [
        {
          'source': 'play',
          'packageName': _package,
          'status': 'approved',
          'withdrawn': 'true',
          'playAction': 'open',
          'archiveAction': 'update',
          'message': message,
        },
        {'status': 'withdrawn'},
      ],
    });
    await tester.scrollUntilVisible(find.text('Application'), 200);
    expect(find.text(message), findsOneWidget);
    expect(find.text('Accord retiré'), findsNWidgets(2));
    expect(find.text('Redemander l’accord'), findsNothing);
    expect(find.textContaining('Installer'), findsNothing);
    expect(find.text('Choisir un nouveau fichier APK'), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('La confirmation précise le sort de la sauvegarde partagée', (
    tester,
  ) async {
    final calls = await _start(tester, {
      'parent': true,
      'admin': true,
      'owner': false,
      'children': [
        {
          ..._child,
          'platform': 'android',
          'apps': [
            {'label': 'Dessin', 'packageName': _package},
          ],
        },
      ],
    });
    await _tap(tester, 'Téléphones');
    final remove = find.byTooltip('Désinstaller à distance');
    await tester.scrollUntilVisible(remove, 200);
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('sauvegarde partagée sera effacée'),
      findsOneWidget,
    );
    expect(
      find.textContaining('restera installée sur les autres appareils'),
      findsOneWidget,
    );
    expect(find.textContaining('nécessitera un nouvel accord'), findsOneWidget);
    await _tap(tester, 'Annuler');
    expect(calls, isEmpty);
  });

  testWidgets('Le choix F-Droid prépare l’APK avant la synchronisation', (
    tester,
  ) async {
    final calls = await _start(tester, {
      'playShare': _package,
    }, playResult: 'preparing');
    await _tap(tester, 'Télécharger un APK depuis F-Droid');
    expect(calls.single.method, 'requestPlay');
    expect(calls.single.arguments, {'link': _link, 'prepareApk': true});
    expect(find.text('Demande enregistrée sur ce téléphone.'), findsNothing);
  });

  testWidgets('L’accord Play seul ne relance pas F-Droid après un échec', (
    tester,
  ) async {
    final calls = await _start(tester, {
      'fdroid': {
        'name': _package,
        'phase': 'error',
        'error': 'Aucune version compatible.',
      },
    });
    await _tap(tester, 'Demander seulement l’accord Google Play');
    expect(calls.map((c) => c.method), ['requestPlay', 'sync']);
    expect(calls.first.arguments, {'link': _link});
  });

  testWidgets('Managed Google Play exige un accord sans préparer d’APK', (
    tester,
  ) async {
    final calls = await _start(tester, {
      'playShare': _package,
      'managedPlay': true,
      'owner': false,
      'guarded': false,
    });
    expect(find.textContaining('APKCombo'), findsNothing);
    await _tap(tester, 'Demander cette application');
    expect(calls, isEmpty);
    await _tap(tester, 'Demander');
    expect(calls.map((c) => c.method), ['requestPlay', 'sync']);
    expect(calls.first.arguments, {'link': _link, 'managedConsent': true});
  });

  for (final shared in [true, false]) {
    testWidgets('APKCombo attend la sélection du fichier (partage = $shared)', (
      tester,
    ) async {
      final calls = await _start(tester, {if (shared) 'playShare': _package});
      await _tap(tester, 'Préparer un APK avec APKCombo');
      expect(calls, isEmpty);
      if (!shared) await tester.enterText(find.byType(TextField), _link);
      await _tap(tester, 'Copier le lien et ouvrir APKCombo');
      expect(calls.single.method, 'openApkCombo');
      expect(calls.single.arguments, {'link': _link});
      expect(find.text('Demander cette application'), findsNothing);
      await _tap(tester, 'Choisir l’APK téléchargé');
      expect(calls.map((c) => c.method), ['openApkCombo', 'pick', 'sync']);
      expect(calls[1].arguments, {'packageName': _package, 'apkCombo': true});
    });
  }

  testWidgets('Fermer APKCombo ne crée pas de demande', (tester) async {
    final calls = await _start(tester, {'apkCombo': _package});
    await _tap(tester, 'Annuler');
    expect(calls.single.method, 'dismissPlay');
    expect(find.text('Choisir l’APK téléchargé'), findsNothing);
  });

  testWidgets(
    'Le parent voit le certificat et autorise uniquement le fichier APKCombo',
    (tester) async {
      final calls = await _start(tester, {
        'parent': true,
        'owner': false,
        'admin': true,
        'requests': [
          {
            ..._play,
            'source': null,
            'apkOrigin': 'apkcombo',
            'size': 2048,
            'version': '2.0',
            'sha256': '1' * 64,
            'signerSha256': '2' * 64,
          },
        ],
      });
      expect(find.textContaining('Import via APKCombo'), findsOneWidget);
      await _tap(tester, 'Autoriser');
      expect(find.textContaining('2' * 64), findsOneWidget);
      expect(find.textContaining('Sauvegarder et installer'), findsNothing);
      await _tap(tester, 'Autoriser');
      expect(calls.last.method, 'respond');
      expect(calls.last.arguments, {
        'channel': _childChannel,
        'id': _play['id'],
        'approve': true,
      });
    },
  );

  testWidgets(
    'Une fiche peut servir à sélectionner un APK précis avant accord',
    (tester) async {
      final calls = await _start(tester, {'playShare': _package});
      await _tap(tester, 'Choisir son APK pour l’installation automatique');
      expect(calls.map((c) => c.method), ['pick', 'sync']);
      expect(calls.first.arguments, {'packageName': _package});
      expect(find.text('Demander cette application'), findsNothing);
    },
  );

  testWidgets('La surveillance du Play Store exige un accord explicite', (
    tester,
  ) async {
    final calls = await _start(tester, {'admin': true});
    await _tap(tester, 'Réglages');
    await tester.scrollUntilVisible(find.text('Tentatives Google Play'), 180);
    await _tap(tester, 'Tentatives Google Play');
    await _tap(tester, 'Annuler');
    expect(calls, isEmpty);
    await _tap(tester, 'Tentatives Google Play');
    await _tap(tester, 'Accepter et continuer');
    expect(calls.single.method, 'playClicks');
    expect(calls.single.arguments, {'active': true});
  });

  testWidgets(
    'Un push ne dévoile rien avant déverrouillage et ne prend aucune décision',
    (tester) async {
      final calls = await _start(tester, {
        'parent': true,
        'owner': false,
        'requests': [_play],
      });
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('openRequests'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text(_package), findsNothing);
      await tester.enterText(find.byType(TextField), 'phrase parentale');
      await _tap(tester, 'Déverrouiller');
      expect(calls.map((c) => c.method), ['unlock', 'sync']);
      expect(find.text('Empreintes SHA-256'), findsNothing);
      await _tap(tester, 'Vérifier la fiche dans Google Play');
      expect(find.text('Fiche Google Play de test'), findsOneWidget);
      expect(find.text('Package · $_package'), findsOneWidget);
      expect(calls.map((c) => c.method), ['unlock', 'sync']);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, 'Autoriser');
      expect(find.text('Autoriser cette application ?'), findsOneWidget);
      await _tap(tester, 'Autoriser');
      expect(calls.map((c) => c.method), ['unlock', 'sync', 'respond']);
      expect(calls.last.arguments, {
        'channel': _childChannel,
        'id': _play['id'],
        'approve': true,
      });
    },
  );

  testWidgets('Une tentative sans identifiant peut seulement être refusée', (
    tester,
  ) async {
    final calls = await _start(tester, {
      'parent': true,
      'admin': true,
      'owner': false,
      'requests': [
        {..._play, 'packageName': '', 'label': 'Application non identifiée'},
      ],
    });
    expect(find.text('Autoriser'), findsNothing);
    expect(find.text('Vérifier la fiche dans Google Play'), findsNothing);
    await _tap(tester, 'Refuser');
    await _tap(tester, 'Refuser');
    expect(calls.first.arguments['approve'], false);
    expect(calls.single.method, 'respond');
  });

  for (final ios in [true, false]) {
    testWidgets(
      'Inscription et retrait des notifications sur ${ios ? 'iOS' : 'Android'}',
      (tester) async {
        final calls = await _start(tester, {
          'parent': true,
          'ios': ios,
          'owner': false,
          'admin': true,
        });
        await _tap(tester, 'Réglages');
        await _tap(tester, 'Notifications des demandes');
        expect(find.text('Inscription réussie'), findsOneWidget);
        await _tap(tester, 'Notifications des demandes');
        expect(calls.map((c) => c.method), [
          if (!ios) 'requestPushPermission',
          'enablePush',
          'disablePush',
        ]);
      },
    );
  }

  testWidgets('Le relais proposé par défaut est le domaine MDM du projet', (
    tester,
  ) async {
    await _start(tester, {
      'parent': true,
      'owner': false,
      'admin': true,
      'relay': false,
      'server': '',
    });
    await _tap(tester, 'Réglages');
    await _tap(tester, 'Relais familial');
    expect(find.text('https://mdm.corevault.fr'), findsOneWidget);
  });
}
