import 'package:material_ui/material_ui.dart';

import '../../models/playlist_source.dart';
import '../../scope.dart';
import '../../services/catalog/catalog.dart';
import '../../services/sync/device_link.dart';
import '../../services/guide/guide.dart';
import '../../services/labels.dart';
import '../../theme.dart';
import '../../widgets/brand.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/update_card.dart';
import 'connect_tv.dart';
import 'playlist_actions.dart';
import 'settings_tiles.dart';
import 'source_cards.dart';

/// Réglages, ouverts par la roue dentée.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.onExplore,
    required this.onShowVideos,
    this.onConnectPhone,
    this.margin = EdgeInsets.zero,
  });

  /// Bords que l'écran peut rogner.
  final EdgeInsets margin;

  /// Ouvre la liste des chaînes.
  final VoidCallback onExplore;

  /// Ouvre la bibliothèque sur une source.
  final ValueChanged<PlaylistSource> onShowVideos;

  /// Sur la télé, montre comment la connecter à un téléphone.
  final VoidCallback? onConnectPhone;

  static Future<void> open(
    BuildContext context, {
    required VoidCallback onExplore,
    required ValueChanged<PlaylistSource> onShowVideos,
    VoidCallback? onConnectPhone,
    EdgeInsets margin = EdgeInsets.zero,
  }) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => SettingsScreen(
        margin: margin,
        onExplore: onExplore,
        onShowVideos: onShowVideos,
        onConnectPhone: onConnectPhone,
      ),
    ),
  );

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _refreshingGuide = false;
  bool _checkingUpdates = false;

  Catalog get _catalog => context.catalog;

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
    context.updates.offerAgain();
    await checkUpdates(context);
    if (mounted) setState(() => _checkingUpdates = false);
  }

  @override
  Widget build(BuildContext context) {
    final guide = context.guide;
    final availability = context.availability;
    final padding = MediaQuery.paddingOf(context) + widget.margin;
    return Scaffold(
      body: Stack(
        children: [
          const BrandGlow(),
          ListView(
            // Rien ne passe sous la barre de navigation d'Android.
            padding: EdgeInsets.only(
              left: widget.margin.left,
              right: widget.margin.right,
              top: padding.top + 8,
              bottom: padding.bottom + 24,
            ),
            children: [
              const _Header(),
              if (context.tvLink case final link?) _buildTvLink(link),
              const ImportCard(),
              SourcesCard(
                onExplore: widget.onExplore,
                onShowVideos: widget.onShowVideos,
              ),
              if (context.phoneLink case final link?) _buildPhoneLink(link),
              SettingsCard(
                children: [
                  SettingsTile(
                    icon: Icons.calendar_month_outlined,
                    title: 'Guide TV',
                    subtitle:
                        '${Guide.sourceName} · ${guideStatus(guide.updatedAt)}'
                        '${guide.isFull || guide.updatedAt == null ? '' : '\nTNT seulement, les autres chaînes arrivent en Wi-Fi'}',
                    trailing: RoundButton(
                      tooltip: 'Actualiser le guide TV',
                      icon: Icons.refresh,
                      busy: _refreshingGuide,
                      onPressed: () => _refreshGuide(guide),
                    ),
                  ),
                ],
              ),
              SettingsCard(
                children: [
                  SwitchTile(
                    icon: Icons.cloud_off,
                    title: 'Masquer les chaînes indisponibles',
                    subtitle: 'Testées en Wi-Fi quand elles s’affichent',
                    value: availability.hideUnavailable,
                    onChanged: availability.saveHideUnavailable,
                  ),
                ],
              ),
              const UpdateCard(),
              SettingsCard(
                children: [
                  SettingsTile(
                    icon: Icons.system_update,
                    title: 'Zappio ${context.updates.installedName}',
                    subtitle: 'Rechercher une mise à jour',
                    trailing: RoundButton(
                      tooltip: 'Rechercher une mise à jour',
                      icon: Icons.refresh,
                      busy: _checkingUpdates,
                      onPressed: _checkUpdates,
                    ),
                  ),
                  SwitchTile(
                    icon: Icons.troubleshoot,
                    title: 'Mode diagnostic',
                    subtitle: 'Comprendre une chaîne qui ne se lance pas',
                    value: _catalog.debug,
                    onChanged: _catalog.saveDebug,
                  ),
                  SettingsTile(
                    icon: Icons.info_outline,
                    title: 'Licences',
                    onTap: () => showLicensePage(
                      context: context,
                      applicationName: 'Zappio',
                      applicationVersion: context.updates.installedName,
                    ),
                    trailing: settingsChevron,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPhoneLink(PhoneLink link) => SettingsCard(
    children: [
      SettingsTile(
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
            : 'Favoris et vidéos commencées se suivent dans les deux sens',
        onTap: () =>
            link.count == 0 ? connectTv(context, link) : showTvs(context, link),
        trailing: settingsChevron,
      ),
    ],
  );

  Widget _buildTvLink(TvLink link) => SettingsCard(
    children: [
      SettingsTile(
        icon: Icons.phonelink,
        title: link.isLinked ? 'Téléphone connecté' : 'Connecter mon téléphone',
        subtitle: !link.isLinked
            ? 'Y reprendre ses sources, favoris et vidéos commencées'
            : link.receivedAt == null
            ? 'En attente de ses données'
            : 'Dernier changement reçu : ${shortDate(link.receivedAt!)}',
        onTap: () => link.isLinked
            ? _confirmUnlink(link)
            : widget.onConnectPhone?.call(),
        trailing: settingsChevron,
      ),
    ],
  );

  Future<void> _confirmUnlink(TvLink link) async {
    final confirmed = await confirm(
      context,
      title: 'Déconnecter le téléphone ?',
      message:
          'Cette télé garde ses sources et ses favoris, mais les deux '
          'appareils ne se suivront plus.',
      action: 'Déconnecter',
    );
    if (confirmed) await link.unlink();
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
        const Expanded(child: Text('Réglages', style: ZText.heavy32)),
      ],
    ),
  );
}
