import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'requests.dart';

class AptoideCatalog extends StatefulWidget {
  const AptoideCatalog({
    super.key,
    required this.channel,
    required this.initial,
  });
  final MethodChannel channel;
  final String initial;

  @override
  State<AptoideCatalog> createState() => _AptoideCatalogState();
}

class _AptoideCatalogState extends State<AptoideCatalog> {
  late final query = TextEditingController(text: widget.initial);
  List<RowData> apps = [];
  String? message;
  bool loading = false;
  RowData? preparing;

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  Future<void> search() async {
    if (loading || preparing != null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      loading = true;
      apps = [];
      message = null;
    });
    try {
      final results = rows(
        await widget.channel.invokeMethod<Object?>('searchAptoide', {
          'query': query.text.trim(),
        }),
      );
      if (!mounted) return;
      apps = results;
      if (apps.isEmpty) {
        message = 'Aucun résultat disponible. Essaie un autre nom.';
      }
    } on PlatformException catch (error) {
      message = error.message ?? 'Recherche impossible.';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> request(RowData app) async {
    if (preparing != null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Demander ${app['label']} ?'),
        content: Text(
          "${app['packageName']}\nVersion ${app['version']} · ${size(app)}\n\n"
          'Familly va télécharger et vérifier le fichier Aptoide sur ce téléphone. '
          'Si ton parent accepte, l’application sera installée automatiquement sur les appareils autorisés.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Demander'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    setState(() {
      preparing = app;
      message = null;
    });
    try {
      await widget.channel.invokeMethod<void>('requestAptoide', {
        'id': app['id'],
        'packageName': app['packageName'],
        'code': app['code'],
      });
      if (mounted) {
        setState(() => preparing = null);
        Navigator.pop(context, true);
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          preparing = null;
          message = error.message ?? 'Impossible de préparer cette version.';
        });
      }
    }
  }

  String size(RowData app) =>
      "${((app['size'] as int) / 1048576).toStringAsFixed(1)} Mio";

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: preparing == null,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Aptoide'),
        automaticallyImplyLeading: preparing == null,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (preparing case final app?) ...[
              Text(
                app['label'] as String,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              space,
              const LinearProgressIndicator(),
              space,
              Text(
                'Téléchargement et vérification du fichier de ${size(app)}…',
              ),
              const Text('Garde Familly ouvert pendant la préparation.'),
            ] else ...[
              TextField(
                controller: query,
                onSubmitted: (_) => search(),
                textInputAction: TextInputAction.search,
                maxLength: 90,
                decoration: const InputDecoration(
                  labelText: 'Nom, paquet ou lien Aptoide',
                  prefixIcon: Icon(Icons.search_rounded),
                  counterText: '',
                ),
              ),
              space,
              FilledButton(
                onPressed: loading ? null : search,
                child: const Text('Rechercher'),
              ),
              space,
              if (loading) const LinearProgressIndicator(),
              if (message != null)
                Text(
                  message!,
                  style: const TextStyle(color: Color(0xff9a3024)),
                ),
              if (apps.isEmpty && !loading && message == null)
                const Text(
                  'Recherche une application gratuite. Seules les versions marquées « Trusted » du catalogue Apps sont proposées.',
                ),
              for (final app in apps)
                Card(
                  child: ListTile(
                    title: Text(app['label'] as String),
                    subtitle: Text(
                      "${app['packageName']}\n${app['version']} · ${size(app)}",
                    ),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => request(app),
                  ),
                ),
            ],
          ],
        ),
      ),
    ),
  );
}
