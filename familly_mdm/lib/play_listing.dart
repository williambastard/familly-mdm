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

String? playPackage(String? url) {
  final uri = Uri.tryParse(url ?? '');
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.authority != 'play.google.com' ||
      uri.hasFragment ||
      uri.path != '/store/apps/details') {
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
