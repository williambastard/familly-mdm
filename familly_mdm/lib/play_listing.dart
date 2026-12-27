import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'components.dart';

/// Shows the official store listing inside Familly MDM so checking it
/// does not suspend or close the parent's session.
class PlayListingPage extends StatefulWidget {
  const PlayListingPage({
    super.key,
    required this.packageName,
    this.appStore = false,
  });

  final String packageName;
  final bool appStore;

  @override
  State<PlayListingPage> createState() => _PlayListingPageState();
}

class _PlayListingPageState extends State<PlayListingPage> {
  late final WebViewController controller;
  String get store => widget.appStore ? 'App Store' : 'Google Play';
  String get host => widget.appStore ? 'apps.apple.com' : 'play.google.com';
  late String title = 'Fiche $store';
  int progress = 0;

  @override
  void initState() {
    super.initState();
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (mounted) setState(() => progress = value);
          },
          onPageFinished: (_) async {
            final pageTitle = await controller.getTitle();
            if (mounted && pageTitle != null && pageTitle.trim().isNotEmpty) {
              setState(() => title = pageTitle.trim());
            }
            if (mounted) setState(() => progress = 100);
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            return uri?.scheme == 'https' &&
                    uri?.host == host &&
                    uri?.userInfo == '' &&
                    uri?.port == 443
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
        ),
      )
      ..loadRequest(
        widget.appStore
            ? Uri.https(host, '/fr/app/id${widget.packageName}')
            : Uri.https(host, '/store/apps/details', {
                'id': widget.packageName,
                'hl': 'fr',
                'gl': 'FR',
              }),
      );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('Fiche $store'),
      bottom: progress < 100
          ? PreferredSize(
              preferredSize: const Size.fromHeight(3),
              child: LinearProgressIndicator(
                value: progress == 0 ? null : progress / 100,
                color: forest,
                backgroundColor: mint,
              ),
            )
          : null,
    ),
    body: Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          color: Colors.white,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.appStore ? 'Nom sur l’App Store' : 'Nom sur Google Play',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${widget.appStore ? 'Identifiant' : 'Package'} · ${widget.packageName}',
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        Expanded(child: WebViewWidget(controller: controller)),
      ],
    ),
  );
}

bool _playPage(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host == 'play.google.com' &&
    uri.userInfo.isEmpty &&
    uri.port == 443 &&
    (uri.path == '/store/search' ||
        uri.path == '/store/apps' ||
        uri.path == '/store/games' ||
        uri.path.startsWith('/store/apps/'));

String? playPackage(String? url) {
  final uri = Uri.tryParse(url ?? '');
  if (uri == null || !_playPage(uri) || uri.path != '/store/apps/details') {
    return null;
  }
  final List<String>? ids;
  try {
    ids = uri.queryParametersAll['id'];
  } on FormatException {
    return null;
  }
  if (ids == null || ids.length != 1) return null;
  final name = ids.single;
  if (name.length > 255 ||
      name == 'org.familly.mdm' ||
      !RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$')
          .hasMatch(name)) {
    return null;
  }
  return name;
}

/// Keep the request button outside the website. A page can never send a
/// decision or request by itself, even when it changes the URL in place.
class PlayPickerPage extends StatefulWidget {
  const PlayPickerPage({super.key});

  @override
  State<PlayPickerPage> createState() => _PlayPickerPageState();
}

class _PlayPickerPageState extends State<PlayPickerPage> {
  late final WebViewController controller;
  String? selected;
  bool failed = false;
  bool loading = true;
  Uri lastSearch = Uri.https('play.google.com', '/store/apps', {'hl': 'fr'});

  @override
  void initState() {
    super.initState();
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            return uri != null && _playPage(uri)
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageStarted: (_) {
            if (mounted) {
              setState(() {
                selected = null;
                loading = true;
                failed = false;
              });
            }
          },
          onUrlChange: (change) {
            if (mounted && !loading && !failed) {
              setState(() => selected = playPackage(change.url));
            }
          },
          onPageFinished: (url) {
            if (mounted && !failed) {
              setState(() {
                loading = false;
                selected = playPackage(url);
              });
            }
          },
          onWebResourceError: (error) {
            if (mounted && error.isForMainFrame == true) {
              setState(() {
                selected = null;
                failed = true;
                loading = false;
              });
            }
          },
        ),
      )
      ..loadRequest(lastSearch);
  }

  void search(String text) {
    final query = text.trim();
    if (query.isEmpty) return;
    lastSearch = Uri.https('play.google.com', '/store/search', {
      'q': query,
      'c': 'apps',
      'hl': 'fr',
    });
    setState(() => selected = null);
    controller.loadRequest(lastSearch);
  }

  Future<void> choose() async {
    final name = selected;
    if (name == null) return;
    final current = playPackage(await controller.currentUrl());
    if (!mounted || selected != name || current != name || loading || failed) {
      return;
    }
    setState(() => selected = null);
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Demander sur Google Play')),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              textInputAction: TextInputAction.search,
              onSubmitted: search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: 'Rechercher une application',
              ),
            ),
          ),
          if (loading) const LinearProgressIndicator(),
          Expanded(
            child: failed
                ? Center(
                    child: TextButton.icon(
                      onPressed: () => controller.loadRequest(lastSearch),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Réessayer de charger Google Play'),
                    ),
                  )
                : WebViewWidget(controller: controller),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: selected == null
                ? const Text('Ouvre la fiche de l’appli que tu veux demander.')
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        selected!,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        icon: const Icon(Icons.send_rounded),
                        onPressed: choose,
                        label: const Text('Demander à mon parent'),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    ),
  );
}
