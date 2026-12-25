import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/labels.dart';

class ChannelTile extends StatelessWidget {
  const ChannelTile({
    super.key,
    required this.channel,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
  });

  static const height = 72.0;

  final Channel channel;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final country = channel.country;
    final details = [
      if (country != null) countryFlag(country),
      ?channel.quality,
      ...channel.categories.map(categoryLabel),
      ...channel.notes.map(noteLabel),
    ];
    return ListTile(
      leading: ChannelLogo(channel: channel),
      title: Text(channel.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        details.join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: IconButton(
        tooltip: isFavorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
        icon: Icon(isFavorite ? Icons.star : Icons.star_border),
        color: isFavorite ? Theme.of(context).colorScheme.primary : null,
        onPressed: onToggleFavorite,
      ),
      onTap: onTap,
    );
  }
}

class ChannelLogo extends StatelessWidget {
  const ChannelLogo({super.key, required this.channel});

  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final logo = channel.logo;
    final fallback = Center(
      child: Text(
        channel.name.characters.first.toUpperCase(),
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
    return Container(
      width: 56,
      height: 40,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: logo == null
          ? fallback
          : Image.network(
              logo.toString(),
              fit: BoxFit.contain,
              // Certains logos font plusieurs milliers de pixels : on décode
              // à la taille affichée pour ne pas saturer la mémoire.
              cacheWidth: (48 * MediaQuery.devicePixelRatioOf(context)).round(),
              frameBuilder: (_, child, frame, _) =>
                  frame == null ? fallback : child,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}
