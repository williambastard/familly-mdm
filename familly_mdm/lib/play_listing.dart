import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'components.dart';

/// Shows the official Google Play listing inside Familly MDM so checking it
/// does not suspend or close the parent's session.
class PlayListingPage extends StatefulWidget {
  const PlayListingPage({super.key, required this.packageName});

  final String packageName;

  @override
  State<PlayListingPage> createState() => _PlayListingPageState();
}

class _PlayListingPageState extends State<PlayListingPage> {
  late final WebViewController controller;
  String title = 'Fiche Google Play';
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
            return uri?.scheme == 'https' && uri?.host == 'play.google.com'
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
        ),
      )
      ..loadRequest(
        Uri.https('play.google.com', '/store/apps/details', {
          'id': widget.packageName,
          'hl': 'fr',
          'gl': 'FR',
        }),
      );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Fiche Google Play'),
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
              const Text(
                'Nom sur Google Play',
                style: TextStyle(fontSize: 12, color: Colors.black54),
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
                'Package · ${widget.packageName}',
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
