import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/catalog.dart';
import '../services/labels.dart';
import '../services/playlist_repository.dart';
import '../widgets/channel_tile.dart';
import '../widgets/facet_picker.dart';
import 'player_screen.dart';

/// Playlist publique proposée au premier lancement.
const suggestedPlaylist = 'https://iptv-org.github.io/iptv/index.m3u';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.catalog});

  final Catalog catalog;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();

  Catalog get _catalog => widget.catalog;

  @override
  void initState() {
    super.initState();
    _run(_catalog.restore);
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    String? error;
    try {
      await action();
    } on PlaylistException catch (e) {
      error = e.message;
    } on Exception catch (e) {
      debugPrint('Échec de chargement : $e');
      error = 'La playlist n’a pas pu être chargée.';
    }
    if (!mounted) return;
    _syncSearch();
    if (error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  /// Un import ou une remise à zéro vide aussi la recherche côté catalogue.
  void _syncSearch() {
    if (_search.text != _catalog.query) _search.text = _catalog.query;
    _scrollToTop();
  }

  void _scrollToTop() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _importUrl() async {
    final url = await showDialog<String>(
      context: context,
      builder: (_) => const _UrlDialog(),
    );
    if (url != null) await _run(() => _catalog.importUrl(url));
  }

  Future<void> _importFile() => _run(() async {
    // Pas de filtre d'extension : Android ne connaît pas toujours le type
    // « m3u » et griserait alors le fichier. Le contenu est vérifié ensuite.
    final file = await FilePicker.pickFile();
    if (file != null) {
      await _catalog.importFile(file.name, await file.readAsBytes());
    }
  });

  Future<void> _pickCategory() async {
    final choice = await pickFacet(
      context,
      title: 'Rechercher une catégorie',
      allLabel: 'Toutes les catégories',
      facets: _catalog.categories,
      selected: _catalog.category,
    );
    if (choice == null) return;
    _catalog.selectCategory(choice.value);
    _scrollToTop();
  }

  Future<void> _pickCountry() async {
    final choice = await pickFacet(
      context,
      title: 'Rechercher un pays',
      allLabel: 'Tous les pays',
      facets: _catalog.countries,
      selected: _catalog.country,
      leading: countryFlag,
    );
    if (choice == null) return;
    _catalog.selectCountry(choice.value);
    _scrollToTop();
  }

  void _play(Channel channel) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PlayerScreen(channel: channel)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _catalog,
      builder: (context, _) {
        final playlist = _catalog.playlist;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Zappio'),
            actions: [
              if (playlist != null)
                PopupMenuButton<VoidCallback>(
                  tooltip: 'Playlist',
                  enabled: !_catalog.loading,
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    if (playlist.url != null)
                      PopupMenuItem(
                        value: () => _run(_catalog.refresh),
                        child: const Text('Actualiser la playlist'),
                      ),
                    PopupMenuItem(
                      value: _importUrl,
                      child: const Text('Importer une adresse'),
                    ),
                    PopupMenuItem(
                      value: _importFile,
                      child: const Text('Importer un fichier'),
                    ),
                  ],
                ),
            ],
            bottom: _catalog.loading
                ? const PreferredSize(
                    preferredSize: Size.fromHeight(4),
                    child: LinearProgressIndicator(),
                  )
                : null,
          ),
          body: playlist == null ? _buildWelcome() : _buildCatalog(playlist),
        );
      },
    );
  }

  Widget _buildWelcome() {
    if (_catalog.loading) {
      return const Center(child: Text('Chargement des chaînes…'));
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          spacing: 16,
          children: [
            const Icon(Icons.live_tv, size: 72),
            Text(
              'Importez une playlist M3U pour voir ses chaînes.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _importUrl,
              icon: const Icon(Icons.link),
              label: const Text('Importer une adresse'),
            ),
            OutlinedButton.icon(
              onPressed: _importFile,
              icon: const Icon(Icons.folder_open),
              label: const Text('Importer un fichier'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCatalog(Playlist playlist) {
    final channels = _catalog.visible;
    final country = _catalog.country;
    final category = _catalog.category;
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Rechercher une chaîne',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                suffixIcon: _catalog.query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Effacer',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _catalog.search('');
                          _syncSearch();
                        },
                      ),
              ),
              onChanged: (value) {
                _catalog.search(value);
                _scrollToTop();
              },
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              spacing: 8,
              children: [
                FilterChip(
                  label: const Text('Favoris'),
                  selected: _catalog.favoritesOnly,
                  onSelected: (value) {
                    _catalog.showFavoritesOnly(value);
                    _scrollToTop();
                  },
                ),
                if (_catalog.countries.isNotEmpty)
                  FilterChip(
                    label: Text(
                      country == null
                          ? 'Pays'
                          : '${countryFlag(country)} ${countryLabel(country)}',
                    ),
                    selected: country != null,
                    showCheckmark: false,
                    onSelected: (_) => _pickCountry(),
                  ),
                if (_catalog.categories.isNotEmpty)
                  FilterChip(
                    label: Text(
                      category == null ? 'Catégorie' : categoryLabel(category),
                    ),
                    selected: category != null,
                    showCheckmark: false,
                    onSelected: (_) => _pickCategory(),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              '${channels.length} chaîne${channels.length > 1 ? 's' : ''}'
              ' · ${playlist.label}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: channels.isEmpty
                ? _buildNoResult()
                : ListView.builder(
                    controller: _scroll,
                    itemExtent: ChannelTile.height,
                    itemCount: channels.length,
                    itemBuilder: (_, index) {
                      final channel = channels[index];
                      return ChannelTile(
                        channel: channel,
                        isFavorite: _catalog.isFavorite(channel),
                        onTap: () => _play(channel),
                        onToggleFavorite: () =>
                            _catalog.toggleFavorite(channel),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoResult() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          const Text('Aucune chaîne ne correspond.'),
          if (_catalog.hasFilters)
            TextButton(
              onPressed: () {
                _catalog.clearFilters();
                _syncSearch();
              },
              child: const Text('Effacer les filtres'),
            ),
        ],
      ),
    );
  }
}

class _UrlDialog extends StatefulWidget {
  const _UrlDialog();

  @override
  State<_UrlDialog> createState() => _UrlDialogState();
}

class _UrlDialogState extends State<_UrlDialog> {
  final _controller = TextEditingController(text: suggestedPlaylist);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      parseUserUrl(_controller.text);
      Navigator.pop(context, _controller.text);
    } on PlaylistException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Adresse de la playlist'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        autocorrect: false,
        decoration: InputDecoration(errorText: _error, errorMaxLines: 3),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Importer')),
      ],
    );
  }
}
