import 'dart:async';

import 'package:familly_mdm/main.dart';
import 'package:familly_mdm/play_listing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewWidget;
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

late _FakeWebViewController _browser;

class _FakeWebViewPlatform extends WebViewPlatform {
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _FakeNavigationDelegate(params);

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _browser = _FakeWebViewController(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  @override
  Future<void> setOnPageStarted(PageEventCallback callback) async {}

  @override
  Future<void> setOnUrlChange(UrlChangeCallback callback) async {}

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async {}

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
  String? url;

  @override
  Future<String?> currentUrl() async => url;

  void visit(String page) {
    url = page;
    delegate?.pageFinished?.call(page);
  }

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
      visit(params.uri.toString());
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
  Map<String, Object> initial,
) async {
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
      case 'apps':
        return state['inventory'];
      case 'uninstallApp':
        return null;
      case 'consumePlayShare':
        state['playShare'] = '';
        return null;
      case 'requestPlay':
        state['requests'] = [_play];
      case 'unlock':
        state['admin'] = true;
      case 'respond':
        return 'message';
      case 'enablePush':
        state['pushEnabled'] = true;
        state['pushStatus'] = 'Inscription réussie';
      case 'disablePush':
        state['pushEnabled'] = false;
        state['pushStatus'] = 'Notifications désactivées.';
      case 'requestPushPermission':
        return true;
      case 'sync':
      case 'browsePlay':
      case 'openApprovedPlay':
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

  test('Seule une fiche Google Play précise peut être demandée', () {
    expect(playPackage('$_link&hl=fr'), _package);
    for (final url in [
      'https://other.example/store/apps/details?id=$_package',
      'https://play.google.com/store/search?q=dessin',
      'https://play.google.com/store/apps/details?id=%FF',
      '$_link&id=org.other.app',
      '$_link&%69d=org.other.app',
      'https://play.google.com/store/apps/details?id=org.familly.mdm',
      'http://play.google.com/store/apps/details?id=$_package',
    ]) {
      expect(playPackage(url), isNull);
    }
  });

  testWidgets('Un clic Play déjà enregistré ne relance ni fiche ni demande', (
    tester,
  ) async {
    final calls = await _start(tester, {
      'directPlay': true,
      'requests': [
        _play,
        {..._play, 'id': 'tentative', 'packageName': ''},
      ],
    });
    expect(find.textContaining('Touche « Installer »'), findsOneWidget);
    expect(find.byType(WebViewWidget), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, isEmpty);
    await _tap(tester, 'Demander sur Google Play');
    expect(calls.single.method, 'browsePlay');
    expect(find.byType(WebViewWidget), findsNothing);
  });

  for (final accept in [false, true]) {
    testWidgets(
      'Une fiche partagée propose une seule confirmation (accord = $accept)',
      (tester) async {
        final calls = await _start(tester, {'playShare': _package});
        expect(calls.single.method, 'consumePlayShare');
        expect(calls.single.arguments, {'packageName': _package});
        expect(find.textContaining(_package), findsOneWidget);
        expect(find.byType(WebViewWidget), findsNothing);
        calls.clear();
        await _tap(tester, accept ? 'Demander à mon parent' : 'Annuler');
        if (accept) {
          expect(calls.map((c) => c.method), ['requestPlay', 'sync']);
          expect(calls.first.arguments, {'packageName': _package});
        } else {
          expect(calls, isEmpty);
        }
        expect(find.byType(AlertDialog), findsNothing);
      },
    );
  }

  testWidgets('Un partage ne déclenche aucune demande dans l’espace parent', (
    tester,
  ) async {
    final calls = await _start(tester, {'admin': true, 'playShare': _package});
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('Le lien collé doit être une fiche Play précise', (tester) async {
    final calls = await _start(tester, {});
    await tester.scrollUntilVisible(
      find.text('J’ai déjà le lien Google Play'),
      180,
    );
    for (final link in ['https://example.org/details?id=$_package', _link]) {
      await _tap(tester, 'J’ai déjà le lien Google Play');
      await tester.enterText(find.byType(TextField), link);
      await _tap(tester, 'Demander à mon parent');
      if (link != _link) {
        expect(calls, isEmpty);
        expect(
          find.textContaining('Ce lien ne correspond pas'),
          findsOneWidget,
        );
        // The temporary error message covers the link button on small screens.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
    }
    expect(calls.map((c) => c.method), ['requestPlay', 'sync']);
    expect(calls.first.arguments, {'packageName': _package});
    expect(find.byType(WebViewWidget), findsNothing);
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
        },
      ],
    });
    await tester.scrollUntilVisible(find.text('Redemander l’accord'), 200);
    expect(find.text('Accord retiré'), findsOneWidget);
    expect(find.text('Installer'), findsNothing);
    await _tap(tester, 'Redemander l’accord');
    expect(calls.map((c) => c.method), ['requestPlay', 'sync']);
    expect(calls.first.arguments, {'packageName': _package});
  });

  testWidgets('Une ancienne demande de fichier ne peut plus être autorisée', (
    tester,
  ) async {
    final calls = await _start(tester, {
      'admin': true,
      'parent': true,
      'owner': false,
      'requests': [
        {..._play, 'source': null},
      ],
    });
    expect(find.text('Autoriser'), findsNothing);
    expect(find.text('Refuser'), findsOneWidget);
    expect(calls, isEmpty);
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

  testWidgets('Désinstaller sur place exige la confirmation du parent', (
    tester,
  ) async {
    final calls = await _start(tester, {
      'admin': true,
      'inventory': [
        {'label': 'Dessin', 'packageName': _package, 'blocked': false},
        {
          'label': 'Vidéo',
          'packageName': 'org.test.video',
          'blocked': false,
          'system': true,
        },
      ],
    });
    await _tap(tester, 'Applications');
    final remove = find.byTooltip('Désinstaller de cet appareil');
    expect(remove, findsOneWidget);
    expect(find.text('Vidéo'), findsOneWidget);
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.textContaining('tous les profils'), findsOneWidget);
    await _tap(tester, 'Annuler');
    expect(calls.map((call) => call.method), ['apps']);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await _tap(tester, 'Désinstaller');
    expect(calls.map((call) => call.method), ['apps', 'uninstallApp']);
    expect(calls.last.arguments, {'packageName': _package});
  });

  testWidgets('La désinstallation concerne seulement le téléphone choisi', (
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
      findsNothing,
    );
    expect(
      find.textContaining('restera installée sur les autres appareils'),
      findsOneWidget,
    );
    expect(find.textContaining('nécessitera un nouvel accord'), findsOneWidget);
    await _tap(tester, 'Annuler');
    expect(calls, isEmpty);
  });

  for (final (action, label, status) in [
    ('open', 'Installer', 'approved'),
    ('check', 'Vérifier les mises à jour sur Google Play', 'installed'),
  ]) {
    testWidgets(
      'Accord reçu, $label attend le geste de l’enfant et ouvre Play',
      (tester) async {
        final calls = await _start(tester, {
          'requests': [
            {
              'id': 'accord',
              'source': 'play',
              'packageName': _package,
              'status': status,
              'playAction': action,
            },
          ],
        });
        expect(calls, isEmpty);
        if (action == 'check') {
          await tester.scrollUntilVisible(find.text(label), 180);
          expect(find.text('Mettre à jour'), findsNothing);
        } else {
          expect(find.text('Applications autorisées'), findsOneWidget);
        }
        expect(find.text(label), findsOneWidget);
        await _tap(tester, label);
        expect(calls.single.method, 'openApprovedPlay');
        expect(calls.single.arguments, {'id': 'accord'});
      },
    );
  }

  testWidgets('Managed Google Play exige un accord sans préparer d’APK', (
    tester,
  ) async {
    final calls = await _start(tester, {
      'managedPlay': true,
      'owner': false,
      'guarded': false,
    });
    await tester.scrollUntilVisible(
      find.text('J’ai déjà le lien Google Play'),
      180,
    );
    await _tap(tester, 'J’ai déjà le lien Google Play');
    await tester.enterText(find.byType(TextField), _link);
    await _tap(tester, 'Continuer');
    expect(calls, isEmpty);
    await _tap(tester, 'Demander');
    expect(calls.map((c) => c.method), ['requestPlay', 'sync']);
    expect(calls.first.arguments, {
      'packageName': _package,
      'managedConsent': true,
    });
  });

  testWidgets('La surveillance du Play Store exige un accord explicite', (
    tester,
  ) async {
    final calls = await _start(tester, {'admin': true});
    await _tap(tester, 'Réglages');
    await tester.scrollUntilVisible(
      find.text('Demandes depuis le Play Store'),
      180,
    );
    expect(find.text('Ouvrir les réglages d’accessibilité'), findsNothing);
    await _tap(tester, 'Demandes depuis le Play Store');
    await _tap(tester, 'Annuler');
    expect(calls, isEmpty);
    await _tap(tester, 'Demandes depuis le Play Store');
    await _tap(tester, 'Accepter et continuer');
    expect(calls.single.method, 'playClicks');
    expect(calls.single.arguments, {'active': true});
  });

  testWidgets(
    'Le parent peut rouvrir Accessibilité si Android a coupé le service',
    (tester) async {
      final calls = await _start(tester, {
        'admin': true,
        'playConsent': true,
        'playClicks': false,
      });
      await _tap(tester, 'Réglages');
      const shortcut = 'Ouvrir les réglages d’accessibilité';
      await tester.scrollUntilVisible(find.text(shortcut), 180);
      expect(find.textContaining('Service Android inactif'), findsOneWidget);
      expect(calls, isEmpty);
      await _tap(tester, shortcut);
      expect(calls.single.method, 'playClicks');
      expect(calls.single.arguments, {'active': true});
    },
  );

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
      expect(_browser.url, startsWith(_link));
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
