import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../services/video_library.dart';
import '../theme.dart';
import '../widgets/availability_watch.dart';
import '../widgets/channel_widgets.dart';
import '../widgets/programme_widgets.dart';
import '../widgets/video_widgets.dart';

/// Marges : beaucoup de télés rognent les bords de l'image.
const tvMargin = EdgeInsets.symmetric(horizontal: 40, vertical: 24);

/// Élément que la télécommande peut choisir : contour citron et léger
/// agrandissement. Il défile de lui-même au milieu de l'écran.
class TvButton extends StatefulWidget {
  const TvButton({
    super.key,
    required this.onTap,
    required this.builder,
    this.label,
    this.autofocus = false,
    this.focusNode,
    this.radius = 16,
    this.scale = 1.05,
  });

  final VoidCallback onTap;
  final Widget Function(BuildContext context, bool focused) builder;

  /// Pour les lecteurs d'écran, à la place du contenu.
  final String? label;

  /// Choisi dès l'apparition de la page.
  final bool autofocus;
  final FocusNode? focusNode;
  final double radius;
  final double scale;

  @override
  State<TvButton> createState() => _TvButtonState();
}

class _TvButtonState extends State<TvButton> {
  FocusNode? _own;
  bool _focused = false;

  FocusNode get _node => widget.focusNode ?? (_own ??= FocusNode());

  @override
  void initState() {
    super.initState();
    if (!widget.autofocus) return;
    // `Focus.autofocus` ne prend pas la main sur la page précédente.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _node.requestFocus();
    });
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  void _onFocus(bool focused) {
    setState(() => _focused = focused);
    if (!focused) return;
    Scrollable.ensureVisible(
      context,
      alignment: 0.5,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
    focusNode: _node,
    onFocusChange: _onFocus,
    actions: {
      ActivateIntent: CallbackAction<ActivateIntent>(
        onInvoke: (_) {
          widget.onTap();
          return null;
        },
      ),
    },
    child: Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: widget.label != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _focused ? widget.scale : 1,
          duration: const Duration(milliseconds: 120),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              border: Border.all(
                color: _focused ? ZColors.lime : Colors.transparent,
                width: 3,
                strokeAlign: BorderSide.strokeAlignOutside,
              ),
            ),
            child: widget.builder(context, _focused),
          ),
        ),
      ),
    ),
  );
}

/// Bouton avec un texte, et parfois une icône.
class TvPill extends StatelessWidget {
  const TvPill({
    super.key,
    required this.text,
    required this.onTap,
    this.icon,
    this.selected = false,
    this.autofocus = false,
    this.focusNode,
  });

  final String text;
  final IconData? icon;

  /// Citron : choix en cours, ou action principale.
  final bool selected;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TvButton(
    onTap: onTap,
    autofocus: autofocus,
    focusNode: focusNode,
    builder: (context, focused) {
      final light = focused || selected;
      final color = light ? Colors.black : Colors.white;
      return Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: focused
              ? Colors.white
              : selected
              ? ZColors.lime
              : ZColors.surfaceHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            if (icon != null) Icon(icon, size: 22, color: color),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class TvTitle extends StatelessWidget {
  const TvTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
  );
}

/// Rangée à parcourir avec gauche et droite.
class TvRail extends StatelessWidget {
  const TvRail({
    super.key,
    required this.title,
    required this.height,
    required this.keys,
    required this.itemBuilder,
  });

  final String title;
  final double height;

  /// Un repère stable par élément : la sélection suit un élément déplacé.
  final List<String> keys;
  final Widget Function(int index) itemBuilder;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(tvMargin.left, 14, tvMargin.right, 0),
        child: Text(
          title,
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
        ),
      ),
      SizedBox(
        height: height + 24,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          // Laisse dépasser l'élément agrandi.
          clipBehavior: Clip.none,
          padding: EdgeInsets.symmetric(
            horizontal: tvMargin.left,
            vertical: 12,
          ),
          itemCount: keys.length,
          findChildIndexCallback: (key) {
            final index = keys.indexOf((key as ValueKey<String>).value);
            return index < 0 ? null : index;
          },
          itemBuilder: (_, index) => Padding(
            key: ValueKey(keys[index]),
            padding: const EdgeInsets.only(right: 16),
            child: itemBuilder(index),
          ),
        ),
      ),
    ],
  );
}

class TvChannelCard extends StatelessWidget {
  const TvChannelCard({
    super.key,
    required this.channel,
    required this.onTap,
    this.autofocus = false,
  });

  static const width = 156.0;
  static const height = 138.0;

  final Channel channel;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final now = GuideScope.of(context).current(channel);
    final unavailable = unavailableLabel(
      AvailabilityScope.of(context).stateOf(channel),
    );
    return SizedBox(
      width: width,
      height: height,
      child: AvailabilityWatch(
        channel: channel,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TvButton(
                label: [channel.name, ?unavailable, ?now?.title].join(', '),
                autofocus: autofocus,
                onTap: onTap,
                builder: (_, focused) => Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                  decoration: BoxDecoration(
                    color: focused ? ZColors.surfaceHigh : ZColors.surface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: ChannelLogo(channel: channel, width: 110),
                        ),
                      ),
                      if (now != null) ...[
                        const SizedBox(height: 6),
                        ProgrammeProgress(programme: now, height: 4),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            _Line(channel.name),
            _Line(unavailable ?? now?.title ?? '', muted: true),
          ],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.text, {this.muted = false});

  final String text;
  final bool muted;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: muted
        ? const TextStyle(fontSize: 13, height: 1.3, color: ZColors.muted)
        : const TextStyle(
            fontSize: 15,
            height: 1.3,
            fontWeight: FontWeight.w600,
          ),
  );
}

class TvVideoCard extends StatelessWidget {
  const TvVideoCard({
    super.key,
    required this.item,
    required this.catalog,
    required this.onTap,
    this.poster = false,
    this.resume = false,
    this.autofocus = false,
  });

  static double widthOf({required bool poster}) => poster ? 122 : 200;
  static double heightOf({required bool poster}) => (poster ? 183 : 113) + 48;

  final LibraryItem item;
  final Catalog catalog;
  final bool poster;

  /// Montre l'épisode et le temps restant.
  final bool resume;
  final bool autofocus;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final width = widthOf(poster: poster);
    final height = heightOf(poster: poster);
    final (title, detail) = _describe();
    final progress = switch (item) {
      SingleVideo(:final video) => catalog.progressOf(video),
      Show() => null,
    };
    return SizedBox(
      width: width,
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TvButton(
              label: [title, detail].where((t) => t.isNotEmpty).join(', '),
              autofocus: autofocus,
              onTap: onTap,
              builder: (_, _) => ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    VideoImage(
                      url: item.image,
                      name: item.name,
                      catalog: catalog,
                      size: poster ? height : width,
                    ),
                    if (progress != null)
                      Positioned(
                        left: 10,
                        right: 10,
                        bottom: 9,
                        child: WatchedBar(progress),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          _Line(title),
          _Line(detail, muted: true),
        ],
      ),
    );
  }

  (String, String) _describe() {
    switch (item) {
      case Show(:final name, :final episodes):
        return (
          name,
          '${episodes.length} épisode${episodes.length > 1 ? 's' : ''}',
        );
      case SingleVideo(:final video):
        final duration = catalog.durationOf(video);
        if (!resume) {
          return (video.name, duration == null ? '' : videoLength(duration));
        }
        return (
          catalog.library.showOf(video)?.name ?? video.name,
          [
            ?catalog.library.episodeOf(video)?.code,
            ?timeLeft(catalog, video),
          ].join(' · '),
        );
    }
  }
}

/// Liste de choix. Renvoie `null` si l'on renonce.
Future<T?> tvPick<T>(
  BuildContext context, {
  required String title,
  required List<(T, String)> choices,
  required T selected,
}) => showDialog<T>(
  context: context,
  builder: (context) => Dialog(
    backgroundColor: ZColors.surface,
    child: SizedBox(
      width: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
            child: Text(
              title,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              itemCount: choices.length,
              itemExtent: 52,
              // La sélection doit exister dès l'ouverture, même loin.
              controller: ScrollController(
                initialScrollOffset:
                    (choices.indexWhere((c) => c.$1 == selected) - 2).clamp(
                      0,
                      choices.length,
                    ) *
                    52,
              ),
              itemBuilder: (context, index) {
                final (value, text) = choices[index];
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: TvButton(
                    scale: 1,
                    radius: 12,
                    autofocus: value == selected,
                    onTap: () => Navigator.pop(context, value),
                    builder: (_, focused) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: focused ? ZColors.surfaceHigh : null,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 17),
                            ),
                          ),
                          if (value == selected)
                            const Icon(Icons.check, color: ZColors.lime),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  ),
);
