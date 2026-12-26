import 'package:material_ui/material_ui.dart';

import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/device_link.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../services/playlist_repository.dart';
import '../services/updates.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../tv/tv_connect_page.dart';
import '../widgets/link_scope.dart';
import '../widgets/update_card.dart';
import 'connect_tv.dart';
import 'playlist_actions.dart';
import 'source_sheet.dart';

/// Réglages, ouverts par la roue dentée.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.catalog,
    required this.updates,
    required this.onExplore,
    required this.onShowVideos,
    this.margin = EdgeInsets.zero,
  });

  final Catalog catalog;
  final Updates updates;

  /// Bords que l'écran peut rogner.
  final EdgeInsets margin;

  /// Ouvre la liste des chaînes.
  final VoidCallback onExplore;

  /// Ouvre la bibliothèque sur une source.
  final ValueChanged<PlaylistSource> onShowVideos;

  static Future<void> open(
    BuildContext context,
    Catalog catalog,
    Updates updates, {
    required VoidCallback onExplore,
    required ValueChanged<PlaylistSource> onShowVideos,
    EdgeInsets margin = EdgeInsets.zero,
  }) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => SettingsScreen(
        catalog: catalog,
        updates: updates,
        margin: margin,
        onExplore: onExplore,
        onShowVideos: onShowVideos,
      ),
    ),
  );

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _refreshingGuide = false;
  bool _checkingUpdates = false;

  Catalog get _catalog => widget.catalog;

  Future<void> _refreshGuide(Guide guide) async {
    setState(() => _refreshingGuide = true);
    await runLoading(
      context,
      guide.refresh,
      failure: 'Le guide TV n’a pas pu être téléchargé.',
    );
    if (mounted) setState(() => _refreshingGuide = false);
  }

  Future<void> _checkUpdates() async {
    setState(() => _checkingUpdates = true);
    widget.updates.offerAgain();
    await checkUpdates(context, widget.updates);
    if (mounted) setState(() => _checkingUpdates = false);
  }

  Future<void> _setDebug(bool value) async {
    await _catalog.saveDebug(value);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final guide = GuideScope.of(context);
    final availability = AvailabilityScope.of(context);
    final padding = MediaQuery.paddingOf(context) + widget.margin;
    return Scaffold(
      body: Stack(
        children: [
          const BrandGlow(),
          ListenableBuilder(
            listenable: Listenable.merge([_catalog, widget.updates]),
            builder: (context, _) => ListView(
              // Rien ne passe sous la barre de navigation d'Android.
              padding: EdgeInsets.only(
                left: widget.margin.left,
                right: widget.margin.right,
                top: padding.top + 8,
                bottom: padding.bottom + 24,
              ),
              children: [
                const _Header(),
                if (LinkScope.of(context)?.tv case final link?)
                  _buildTvLink(link),
                _buildPlaylist(),
                _buildSources(),
                if (LinkScope.of(context)?.phone case final link?)
                  _buildPhoneLink(link),
                _Card(
                  children: [
                    _Tile(
                      icon: Icons.calendar_month_outlined,
                      title: 'Guide TV',
                      subtitle:
                          '${Guide.sourceName} · ${guideStatus(guide.updatedAt)}'
                          '${guide.isFull || guide.updatedAt == null ? '' : '\nTNT seulement, les autres chaînes arrivent en Wi-Fi'}',
                      trailing: _RoundButton(
                        tooltip: 'Actualiser le guide TV',
                        icon: Icons.refresh,
                        busy: _refreshingGuide,
                        onPressed: () => _refreshGuide(guide),
                      ),
                    ),
                  ],
                ),
                _Card(
                  children: [
                    MergeSemantics(
                      child: _Tile(
                        icon: Icons.cloud_off,
                        title: 'Masquer les chaînes indisponibles',
                        subtitle: 'Testées en Wi-Fi quand elles s’affichent',
                        onTap: () => availability.saveHideUnavailable(
                          !availability.hideUnavailable,
                        ),
                        trailing: Switch(
                          value: availability.hideUnavailable,
                          inactiveThumbColor: ZColors.muted,
                          onChanged: availability.saveHideUnavailable,
                        ),
                      ),
                    ),
                  ],
                ),
                UpdateCard(updates: widget.updates),
                _Card(
                  children: [
                    _Tile(
                      icon: Icons.system_update,
                      title: 'Zappio ${widget.updates.installedName}',
                      subtitle: 'Rechercher une mise à jour',
                      trailing: _RoundButton(
                        tooltip: 'Rechercher une mise à jour',
                        icon: Icons.refresh,
                        busy: _checkingUpdates,
                        onPressed: _checkUpdates,
                      ),
                    ),
                    MergeSemantics(
                      child: _Tile(
                        icon: Icons.troubleshoot,
                        title: 'Mode diagnostic',
                        subtitle: 'Comprendre une chaîne qui ne se lance pas',
                        onTap: () => _setDebug(!_catalog.debug),
                        trailing: Switch(
                          value: _catalog.debug,
                          inactiveThumbColor: ZColors.muted,
                          onChanged: _setDebug,
                        ),
                      ),
                    ),
                    _Tile(
                      icon: Icons.info_outline,
                      title: 'Licences',
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: 'Zappio',
                        applicationVersion: widget.updates.installedName,
                      ),
                      trailing: const Padding(
                        padding: EdgeInsets.all(12),
                        child: Icon(Icons.chevron_right, color: ZColors.muted),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static const _chevron = Padding(
    padding: EdgeInsets.all(12),
    child: Icon(Icons.chevron_right, color: ZColors.muted),
  );

  Widget _buildPhoneLink(PhoneLink link) => ListenableBuilder(
    listenable: link,
    builder: (context, _) => _Card(
      children: [
        _Tile(
          icon: Icons.connected_tv,
          title: switch (link.count) {
            0 => 'Connecter une télé',
            1 => 'Télé connectée',
            final count => '$count télés connectées',
          },
          subtitle: link.count == 0
              ? 'Y retrouver sources, favoris et vidéos commencées'
              : link.hasFailed
              ? 'Le dernier envoi a échoué, il sera retenté'
              : 'Elle suit vos sources, favoris et vidéos commencées',
          onTap: () => link.count == 0
              ? connectTv(context, link)
              : showTvs(context, link),
          trailing: _chevron,
        ),
      ],
    ),
  );

  Widget _buildTvLink(TvLink link) => ListenableBuilder(
    listenable: link,
    builder: (context, _) => _Card(
      children: [
        _Tile(
          icon: Icons.phonelink,
          title: link.isLinked
              ? 'Téléphone connecté'
              : 'Connecter mon téléphone',
          subtitle: !link.isLinked
              ? 'Y reprendre ses sources, favoris et vidéos commencées'
              : link.receivedAt == null
              ? 'En attente de ses données'
              : 'Dernier changement reçu : ${shortDate(link.receivedAt!)}',
          onTap: () => link.isLinked
              ? _confirmUnlink(link)
              : TvConnectPage.open(context, link),
          trailing: _chevron,
        ),
      ],
    ),
  );

  Future<void> _confirmUnlink(TvLink link) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Déconnecter le téléphone ?'),
        content: const Text(
          'Cette télé garde ses sources et ses favoris, mais ne suivra plus '
          'les changements faits sur le téléphone.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Déconnecter'),
          ),
        ],
      ),
    );
    if (confirmed == true) await link.unlink();
  }

  Future<void> _showSource(PlaylistSource source) => showSource(
    context,
    _catalog,
    source,
    detail: _describe(source),
    onExplore: () {
      Navigator.pop(context);
      widget.onExplore();
    },
    onShowVideos: () {
      Navigator.pop(context);
      widget.onShowVideos(source);
    },
  );

  Widget _buildSources() {
    final backups = _catalog.index?.updatedAt;
    return _Card(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: SizedBox(
            width: double.infinity,
            child: Text(
              'Choisissez une source pour la modifier',
              style: TextStyle(fontSize: 14, color: ZColors.muted),
            ),
          ),
        ),
        for (final source in _catalog.sources)
          _Tile(
            icon: source.url == null
                ? Icons.description_outlined
                : Icons.dns_outlined,
            title: source.label,
            subtitle: _describe(source),
            onTap: () => _showSource(source),
            trailing: Semantics(
              label: 'Utiliser ${source.label}',
              child: Switch(
                value: source.enabled,
                inactiveThumbColor: ZColors.muted,
                onChanged: _catalog.loading
                    ? null
                    : (value) => runLoading(
                        context,
                        () => _catalog.enableSource(source, value),
                      ),
              ),
            ),
          ),
        _Tile(
          icon: Icons.health_and_safety_outlined,
          title: 'Flux de secours',
          subtitle: backups == null
              ? 'Téléchargés en Wi-Fi depuis iptv-org'
              : 'iptv-org · ${shortDate(backups)}',
          trailing: const SizedBox.shrink(),
        ),
      ],
    );
  }

  String _describe(PlaylistSource source) => [
    if (source.count > 0)
      '${thousands(source.count)} chaîne${source.count > 1 ? 's' : ''}',
    if (source.videos > 0)
      '${thousands(source.videos)} vidéo${source.videos > 1 ? 's' : ''}',
    if (source.url == null)
      'fichier'
    else if (_catalog.isUnreachable(source))
      'injoignable, copie gardée'
    else if (source.updatedAt case final date?)
      shortDate(date),
  ].join(' · ');

  Widget _buildPlaylist() {
    final playlist = _catalog.playlist;
    final channels = _catalog.channels.length;
    final videos = _catalog.library.videos.length;
    final loading = _catalog.loading;
    final active = _catalog.sources.where((s) => s.enabled).length;
    final online = _catalog.sources.any((s) => s.enabled && s.url != null);
    return _Card(
      highlighted: true,
      children: [
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'MES SOURCES',
                style: TextStyle(
                  color: ZColors.lime,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 4),
              if (playlist == null)
                const Text(
                  'Aucune source',
                  style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
                )
              else ...[
                Text.rich(
                  TextSpan(
                    text: thousands(channels > 0 ? channels : videos),
                    style: const TextStyle(
                      fontSize: 42,
                      height: 1.15,
                      fontWeight: FontWeight.w800,
                    ),
                    children: [
                      TextSpan(
                        text: channels == 0
                            ? '  vidéo${videos > 1 ? 's' : ''}'
                            : '  chaîne${channels > 1 ? 's' : ''}',
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    if (channels > 0 && videos > 0)
                      'et ${thousands(videos)} vidéo${videos > 1 ? 's' : ''}',
                    active > 1
                        ? '$active sources réunies, sans doublon'
                        : 'Ajoutez d’autres sources, elles seront réunies',
                  ].join('\n'),
                  style: const TextStyle(color: ZColors.muted),
                ),
              ],
              const SizedBox(height: 18),
              if (online) ...[
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: loading
                        ? null
                        : () => runLoading(context, _catalog.refresh),
                    icon: loading
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                    label: Text(loading ? 'Chargement…' : 'Actualiser'),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              const Padding(
                padding: EdgeInsets.only(top: 6, bottom: 8),
                child: Text(
                  'Ajouter une source',
                  style: TextStyle(color: ZColors.muted),
                ),
              ),
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: _ImportButton(
                      tooltip: 'Importer une adresse',
                      icon: Icons.link,
                      label: 'Adresse',
                      onPressed: loading
                          ? null
                          : () => importFromUrl(context, _catalog),
                    ),
                  ),
                  Expanded(
                    child: _ImportButton(
                      tooltip: 'Importer un fichier',
                      icon: Icons.folder_open,
                      label: 'Fichier',
                      onPressed: loading
                          ? null
                          : () => importFromFile(context, _catalog),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 0, 20, 4),
    child: Row(
      spacing: 4,
      children: [
        IconButton(
          tooltip: 'Retour',
          iconSize: 28,
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        const Expanded(
          child: Text(
            'Réglages',
            style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    ),
  );
}

/// Bloc arrondi, dont les lignes sont séparées par un filet.
class _Card extends StatelessWidget {
  const _Card({required this.children, this.highlighted = false});

  final List<Widget> children;

  /// Teinté de citron, pour le bloc principal.
  final bool highlighted;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [
            highlighted ? ZColors.active : ZColors.surface,
            ZColors.surface,
          ],
          stops: const [0, 0.7],
        ),
        border: Border.all(color: ZColors.outline, width: 0.8),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final (index, child) in children.indexed) ...[
              if (index > 0)
                const Divider(height: 1, indent: 74, color: ZColors.outline),
              child,
            ],
          ],
        ),
      ),
    ),
  );
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.title,
    required this.trailing,
    this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: ZColors.active,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: ZColors.lime, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: const TextStyle(fontSize: 14, color: ZColors.muted),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          trailing,
        ],
      ),
    ),
  );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.tooltip,
    required this.icon,
    required this.busy,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    style: IconButton.styleFrom(
      backgroundColor: ZColors.surfaceHigh,
      foregroundColor: Colors.white,
    ),
    onPressed: busy ? null : onPressed,
    icon: busy
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(icon),
  );
}

class _ImportButton extends StatelessWidget {
  const _ImportButton({
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: SizedBox(
      height: 48,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: ZColors.surfaceHigh,
          foregroundColor: Colors.white,
        ),
        onPressed: onPressed,
        icon: Icon(icon),
        label: Text(label),
      ),
    ),
  );
}
