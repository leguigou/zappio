import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/labels.dart';
import '../theme.dart';
import 'logo_image.dart';

/// Logo de la chaîne, ou son nom si le logo manque ou ne se charge pas.
class ChannelLogo extends StatelessWidget {
  const ChannelLogo({super.key, required this.channel, required this.width});

  final Channel channel;
  final double width;

  @override
  Widget build(BuildContext context) {
    final logo = channel.logo;
    final fallback = Center(
      child: Text(
        channel.name,
        maxLines: 2,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: (width / 6).clamp(10, 18),
          fontWeight: FontWeight.w800,
          height: 1.1,
        ),
      ),
    );
    if (logo == null) return fallback;
    return Image(
      image: LogoImage(
        logo.toString(),
        maxSize: (width * MediaQuery.devicePixelRatioOf(context)).round(),
      ),
      fit: BoxFit.contain,
      frameBuilder: (_, child, frame, _) => frame == null ? fallback : child,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

/// Carte de la grille d'accueil.
class ChannelCard extends StatelessWidget {
  const ChannelCard({super.key, required this.channel, required this.onTap});

  final Channel channel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Semantics(
      button: true,
      label: channel.name,
      excludeSemantics: true,
      onTap: onTap,
      // Le nom sous la carte lance aussi la chaîne.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          children: [
            Expanded(
              // Son propre Material : sinon le fond de la carte déborderait de la
              // grille pendant le défilement.
              child: Material(
                type: MaterialType.transparency,
                child: Ink(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(color: ZColors.outline, width: 0.8),
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [ZColors.surfaceHigh, ZColors.surface],
                    ),
                  ),
                  child: InkWell(
                    borderRadius: radius,
                    onTap: onTap,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: ChannelLogo(channel: channel, width: 90),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              channel.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ligne de liste : logo, séparateur, nom et résumé.
class ChannelRow extends StatelessWidget {
  const ChannelRow({
    super.key,
    required this.channel,
    required this.onTap,
    this.active = false,
    this.trailing,
  });

  static const height = 76.0;

  final Channel channel;
  final VoidCallback onTap;

  /// Chaîne en cours de lecture.
  final bool active;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: active ? ZColors.active : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
            child: Row(
              children: [
                SizedBox(
                  width: 72,
                  height: 44,
                  child: ChannelLogo(channel: channel, width: 72),
                ),
                Container(
                  width: 1,
                  height: 32,
                  margin: const EdgeInsets.symmetric(horizontal: 14),
                  color: ZColors.outline,
                ),
                if (active) ...[
                  const Icon(Icons.graphic_eq, color: ZColors.lime),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        channelDetails(channel),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: ZColors.muted),
                      ),
                    ],
                  ),
                ),
                trailing ?? const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class FavoriteButton extends StatelessWidget {
  const FavoriteButton({
    super.key,
    required this.isFavorite,
    required this.onPressed,
    this.size = 26,
  });

  final bool isFavorite;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: isFavorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
    iconSize: size,
    icon: Icon(isFavorite ? Icons.favorite : Icons.favorite_border),
    color: isFavorite ? ZColors.lime : Colors.white,
    onPressed: onPressed,
  );
}
