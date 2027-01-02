import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/catalog.dart';
import '../services/device.dart';
import '../services/playlist_repository.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/sheets.dart';
import 'playlist_actions.dart';

/// Ce que l'on peut faire d'une source : la renommer, la préférer, l'enlever.
Future<void> showSource(
  BuildContext context,
  Catalog catalog,
  PlaylistSource source, {
  required String detail,
  required VoidCallback onExplore,
  required VoidCallback onShowVideos,
}) async {
  final explorable = source.enabled && catalog.channelsOf(source) > 0;
  final watchable = source.enabled && catalog.videosOf(source).isNotEmpty;
  final action = await showSheet<Future<void> Function()>(
    context,
    (sheet) => SingleChildScrollView(
      padding: sheetPadding(sheet),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          _Header(source: source, detail: detail),
          if (source.url case final url?) _Address('$url'),
          if (explorable || watchable)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  if (explorable)
                    Expanded(
                      child: _Shortcut(
                        icon: Icons.explore_outlined,
                        label: 'Voir ses chaînes',
                        onTap: () => Navigator.pop(sheet, () async {
                          catalog.showSource(source);
                          onExplore();
                        }),
                      ),
                    ),
                  if (watchable)
                    Expanded(
                      child: _Shortcut(
                        icon: Icons.video_library_outlined,
                        label: 'Voir ses vidéos',
                        onTap: () =>
                            Navigator.pop(sheet, () async => onShowVideos()),
                      ),
                    ),
                ],
              ),
            ),
          _Block(
            children: [
              if (catalog.sources.first.id != source.id)
                _Action(
                  icon: Icons.vertical_align_top,
                  label: 'Rendre prioritaire',
                  detail: 'Ses flux seront essayés en premier',
                  onTap: () =>
                      Navigator.pop(sheet, () => catalog.preferSource(source)),
                ),
              _Action(
                icon: Icons.edit_outlined,
                label: 'Renommer',
                onTap: () => Navigator.pop(sheet, () async {
                  final label = await askText(
                    context,
                    title: 'Nom de la source',
                    action: 'Enregistrer',
                    initial: source.label,
                  );
                  if (label != null && label.isNotEmpty) {
                    await catalog.renameSource(source, label);
                  }
                }),
              ),
              _Action(
                icon: Icons.delete_outline,
                label: 'Supprimer',
                color: ZColors.danger,
                onTap: () => Navigator.pop(sheet, () async {
                  final confirmed = await confirm(
                    context,
                    title: 'Supprimer cette source ?',
                    message:
                        '« ${source.label} » et son contenu seront retirés. '
                        'Vos favoris reviendront si vous la remettez.',
                    action: 'Supprimer',
                  );
                  if (confirmed) await catalog.removeSource(source);
                }),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  if (action != null && context.mounted) await runLoading(context, action);
}

class _Header extends StatelessWidget {
  const _Header({required this.source, required this.detail});

  final PlaylistSource source;
  final String detail;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      spacing: 14,
      children: [
        _Icon(
          source.url == null ? Icons.description_outlined : Icons.dns_outlined,
          background: ZColors.active,
          color: ZColors.lime,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                source.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 20,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                source.enabled ? detail : 'Désactivée · $detail',
                style: const TextStyle(fontSize: 14, color: ZColors.muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Adresse complète de la source, à copier d'un appui.
class _Address extends StatefulWidget {
  const _Address(this.url);

  final String url;

  @override
  State<_Address> createState() => _AddressState();
}

class _AddressState extends State<_Address> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.url));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) => _Block(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  const Text(
                    'Adresse',
                    style: TextStyle(fontSize: 13, color: ZColors.muted),
                  ),
                  Text(widget.url, style: const TextStyle(fontSize: 15)),
                ],
              ),
            ),
            // Sur une télé, il n'y a nulle part où la coller.
            if (!DeviceScope.isTvOf(context))
              IconButton(
                tooltip: _copied ? 'Adresse copiée' : 'Copier l’adresse',
                icon: Icon(
                  _copied ? Icons.check : Icons.copy,
                  color: _copied ? ZColors.lime : null,
                ),
                onPressed: _copy,
              ),
          ],
        ),
      ),
    ],
  );
}

class _Icon extends StatelessWidget {
  const _Icon(this.icon, {required this.background, required this.color});

  final IconData icon;
  final Color background;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Icon(icon, color: color, size: 24),
  );
}

/// Bloc arrondi, un ton au-dessus du panneau.
class _Block extends StatelessWidget {
  const _Block({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: ZColors.surfaceHigh,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index > 0)
            const Divider(height: 1, indent: 54, color: ZColors.outline),
          child,
        ],
      ],
    ),
  );
}

/// Grande touche pour aller voir le contenu de la source.
class _Shortcut extends StatelessWidget {
  const _Shortcut({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _Block(
    children: [
      InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
          child: Column(
            spacing: 8,
            children: [
              Icon(icon, color: ZColors.lime, size: 26),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
    this.color = Colors.white,
  });

  final IconData icon;
  final String label;
  final String? detail;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          spacing: 14,
          children: [
            Icon(icon, color: color, size: 24),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 1,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                  if (detail != null)
                    Text(
                      detail!,
                      style: const TextStyle(
                        fontSize: 13,
                        color: ZColors.muted,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
