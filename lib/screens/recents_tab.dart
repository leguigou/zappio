import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/catalog.dart';
import '../widgets/brand.dart';
import '../widgets/channel_widgets.dart';

/// Les dernières chaînes regardées.
class RecentsTab extends StatelessWidget {
  const RecentsTab({
    super.key,
    required this.catalog,
    required this.current,
    required this.onPlay,
  });

  final Catalog catalog;
  final Channel? current;
  final ValueChanged<Channel> onPlay;

  @override
  Widget build(BuildContext context) {
    final channels = catalog.recents;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          TabTitle(
            'Récents',
            action: channels.isEmpty
                ? null
                : TextButton(
                    onPressed: catalog.clearRecents,
                    child: const Text('Effacer'),
                  ),
          ),
          Expanded(
            child: channels.isEmpty
                ? const EmptyState(
                    icon: Icons.history,
                    message:
                        'Les chaînes que vous regardez '
                        's’afficheront ici.',
                  )
                : ListView.builder(
                    itemExtent: ChannelRow.height,
                    itemCount: channels.length,
                    itemBuilder: (_, index) {
                      final channel = channels[index];
                      return ChannelRow(
                        channel: channel,
                        active: channel.key == current?.key,
                        onTap: () => onPlay(channel),
                        trailing: FavoriteButton(
                          isFavorite: catalog.isFavorite(channel),
                          onPressed: () => catalog.toggleFavorite(channel),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
