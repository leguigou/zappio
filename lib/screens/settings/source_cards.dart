import 'package:material_ui/material_ui.dart';

import '../../models/playlist_source.dart';
import '../../scope.dart';
import '../../services/catalog/catalog.dart';
import '../../services/labels.dart';
import '../../theme.dart';
import 'playlist_actions.dart';
import 'settings_tiles.dart';
import 'source_sheet.dart';
import '../../widgets/dialogs.dart';

/// Ce que les sources donnent ensemble, et de quoi en ajouter.
class ImportCard extends StatelessWidget {
  const ImportCard({super.key});

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final playlist = catalog.playlist;
    final channels = catalog.channels.length;
    final videos = catalog.library.videos.length;
    final loading = catalog.loading;
    final active = catalog.sources.where((s) => s.enabled).length;
    final online = catalog.sources.any((s) => s.enabled && s.url != null);
    return SettingsCard(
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
                const Text('Aucune source', style: ZText.heavy30)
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
                            ? '  ${plural(videos, 'vidéo')}'
                            : '  ${plural(channels, 'chaîne')}',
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
                      'et ${counted(videos, 'vidéo')}',
                    active > 1
                        ? '$active sources réunies, sans doublon'
                        : 'Ajoutez d’autres sources, elles seront réunies',
                  ].join('\n'),
                  style: ZText.muted,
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
                        : () => runLoading(context, catalog.refresh),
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
                child: Text('Ajouter une source', style: ZText.muted),
              ),
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: ImportButton(
                      tooltip: 'Importer une adresse',
                      icon: Icons.link,
                      label: 'Adresse',
                      onPressed: loading ? null : () => importFromUrl(context),
                    ),
                  ),
                  Expanded(
                    child: ImportButton(
                      tooltip: 'Importer un fichier',
                      icon: Icons.folder_open,
                      label: 'Fichier',
                      onPressed: loading ? null : () => importFromFile(context),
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

/// La liste des sources, avec de quoi activer et modifier chacune.
class SourcesCard extends StatelessWidget {
  const SourcesCard({
    super.key,
    required this.onExplore,
    required this.onShowVideos,
  });

  /// Ouvre la liste des chaînes.
  final VoidCallback onExplore;

  /// Ouvre la bibliothèque sur une source.
  final ValueChanged<PlaylistSource> onShowVideos;

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final backups = catalog.index?.updatedAt;
    return SettingsCard(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: SizedBox(
            width: double.infinity,
            child: Text(
              'Choisissez une source pour la modifier',
              style: ZText.muted14,
            ),
          ),
        ),
        for (final source in catalog.sources)
          SettingsTile(
            icon: source.url == null
                ? Icons.description_outlined
                : Icons.dns_outlined,
            title: source.label,
            subtitle: _describe(catalog, source),
            onTap: () => _showSource(context, source),
            trailing: Semantics(
              label: 'Utiliser ${source.label}',
              child: Switch(
                value: source.enabled,
                inactiveThumbColor: ZColors.muted,
                onChanged: catalog.loading
                    ? null
                    : (value) => runLoading(
                        context,
                        () => catalog.enableSource(source, value),
                      ),
              ),
            ),
          ),
        SettingsTile(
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

  static String _describe(Catalog catalog, PlaylistSource source) => [
    if (source.count > 0) counted(source.count, 'chaîne'),
    if (source.videos > 0) counted(source.videos, 'vidéo'),
    if (source.url == null)
      'fichier'
    else if (catalog.isUnreachable(source))
      'injoignable, copie gardée'
    else if (source.updatedAt case final date?)
      shortDate(date),
  ].join(' · ');

  Future<void> _showSource(BuildContext context, PlaylistSource source) =>
      showSource(
        context,
        source,
        detail: _describe(context.read()!, source),
        onExplore: () {
          Navigator.pop(context);
          onExplore();
        },
        onShowVideos: () {
          Navigator.pop(context);
          onShowVideos(source);
        },
      );
}
