import 'package:material_ui/material_ui.dart';

import '../scope.dart';
import '../models/channel.dart';
import '../services/catalog.dart';
import '../services/labels.dart';
import '../services/video_library.dart';
import '../theme.dart';
import 'logo_image.dart';

/// Image d'une vidéo. Si elle n'a pas le format de la place disponible, elle est
/// montrée en entier plutôt que coupée ; sans image, un fond de couleur tiré du
/// titre la remplace.
class VideoImage extends StatefulWidget {
  const VideoImage({
    super.key,
    required this.url,
    required this.name,
    required this.size,
    this.fill = false,
  });

  final Uri? url;
  final String name;

  /// Plus grand côté affiché, pour ne pas charger une image trop grande.
  final double size;

  /// Remplit toute la place, quitte à couper.
  final bool fill;

  @override
  State<VideoImage> createState() => _VideoImageState();
}

class _VideoImageState extends State<VideoImage> {
  /// Au-delà, une image est en paysage ; en deçà du second, c'est une affiche.
  /// Entre les deux, plutôt un logo.
  static const _landscape = 1.2;
  static const _poster = 0.85;

  static const _grounds = [
    Color(0xFF24454F),
    Color(0xFF33295A),
    Color(0xFF4A3340),
    Color(0xFF203A62),
    Color(0xFF2C4A3C),
    Color(0xFF54382B),
  ];

  ImageStream? _stream;
  late final _listener = ImageStreamListener(
    _onImage,
    onError: (_, _) => setState(() => _image = null),
  );
  ImageInfo? _image;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(VideoImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        _steps(oldWidget.size) != _steps(widget.size)) {
      _resolve();
    }
  }

  /// Par paliers : la même image sert quand la vignette change de format.
  static int _steps(double size) => (size / 100).ceil() * 100;

  void _resolve() {
    final stream = widget.url == null
        ? null
        : LogoImage(
            '${widget.url}',
            maxSize:
                (_steps(widget.size) * MediaQuery.devicePixelRatioOf(context))
                    .round(),
            photo: true,
          ).resolve(createLocalImageConfiguration(context));
    if (stream?.key != null && stream?.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _image?.dispose();
    _image = null;
    _stream = stream?..addListener(_listener);
  }

  void _onImage(ImageInfo image, bool _) {
    context.read<Catalog>()!.savePoster(widget.url!, _ratio(image) <= _poster);
    setState(() {
      _image?.dispose();
      _image = image;
    });
  }

  static double _ratio(ImageInfo info) => info.image.width / info.image.height;

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) {
      final ground = widget.name.codeUnits.fold(0, (sum, unit) => sum + unit);
      return Container(
        color: _grounds[ground % _grounds.length],
        alignment: Alignment.center,
        child: const Icon(
          Icons.movie_outlined,
          size: 32,
          color: Colors.white54,
        ),
      );
    }
    final ratio = _ratio(image);
    return ColoredBox(
      color: ZColors.surface,
      child: LayoutBuilder(
        builder: (context, box) {
          final fits = box.maxWidth > box.maxHeight
              ? ratio >= _landscape
              : ratio <= _poster;
          return RawImage(
            image: image.image,
            width: double.infinity,
            height: double.infinity,
            fit: widget.fill || fits ? BoxFit.cover : BoxFit.contain,
          );
        },
      ),
    );
  }
}

/// Avancement dans une vidéo commencée.
class WatchedBar extends StatelessWidget {
  const WatchedBar(this.value, {super.key});

  final double value;

  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
    value: value,
    minHeight: 4,
    borderRadius: BorderRadius.circular(2),
    backgroundColor: Colors.white30,
    semanticsLabel: 'Déjà vu',
  );
}

/// Vignette d'une vidéo ou d'une série.
class VideoCard extends StatelessWidget {
  const VideoCard({
    super.key,
    required this.item,
    required this.width,
    required this.onTap,
    this.poster = false,
    this.resume = false,
  });

  final LibraryItem item;
  final double width;
  final VoidCallback onTap;

  /// Au format d'une affiche, en hauteur, plutôt qu'en paysage.
  final bool poster;

  /// Carte de reprise : bouton de lecture et temps restant.
  final bool resume;

  static const _title = TextStyle(
    fontSize: 15,
    height: 1.25,
    fontWeight: FontWeight.w600,
  );
  static const _detail = TextStyle(
    fontSize: 13,
    height: 1.4,
    color: ZColors.muted,
  );

  static double _ratioOf(bool poster) => poster ? 2 / 3 : 16 / 9;

  /// Hauteur d'une carte dont le titre tient sur deux lignes.
  static double heightFor(
    BuildContext context,
    double width, {
    required bool poster,
  }) {
    final text = MediaQuery.textScalerOf(context);
    return width / _ratioOf(poster) +
        8 +
        text.scale(_title.fontSize!) * _title.height! * 2 +
        text.scale(_detail.fontSize!) * _detail.height! +
        2;
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final item = this.item;
    final video = switch (item) {
      SingleVideo(:final video) => video,
      Show() => null,
    };
    final progress = video == null ? null : catalog.progressOf(video);
    final (title, detail) = describeItem(catalog, item, resume: resume);
    return Semantics(
      button: true,
      label: [title, detail].where((t) => t.isNotEmpty).join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: AspectRatio(
                  aspectRatio: _ratioOf(poster),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      VideoImage(
                        url: item.image,
                        name: item.name,
                        size: poster ? width / _ratioOf(true) : width,
                      ),
                      if (resume)
                        const Positioned(
                          left: 12,
                          bottom: 22,
                          child: CircleAvatar(
                            radius: 20,
                            backgroundColor: ZColors.lime,
                            child: Icon(Icons.play_arrow, color: Colors.black),
                          ),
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
              const SizedBox(height: 8),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _title,
              ),
              if (detail.isNotEmpty)
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _detail,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Titre et précision d'une vignette. [resume] : pour reprendre la lecture,
/// l'épisode et le temps restant comptent plus que la durée.
(String, String) describeItem(
  Catalog catalog,
  LibraryItem item, {
  bool resume = false,
}) {
  if (item is! SingleVideo) {
    return (item.name, counted((item as Show).episodes.length, 'épisode'));
  }
  final video = item.video;
  final duration = catalog.durationOf(video);
  if (!resume) {
    return (video.name, duration == null ? '' : videoLength(duration));
  }
  return (
    catalog.library.titleOf(video),
    [
      ?catalog.library.episodeOf(video)?.code,
      ?timeLeft(catalog, video),
    ].join(' · '),
  );
}

/// « Action · 1 h 42 · Déjà vue ».
String videoDetails(Catalog catalog, Channel video, {String? quality}) {
  final duration = catalog.durationOf(video);
  return [
    ...video.categories.map(categoryLabel),
    if (duration != null) videoLength(duration),
    ?quality,
    if (catalog.positionOf(video) == null && catalog.isWatched(video))
      'Déjà vue',
  ].join(' · ');
}

/// « 2 saisons · 16 épisodes ».
String showDetails(Show show) => [
  counted(show.seasons.length, 'saison'),
  counted(show.episodes.length, 'épisode'),
].join(' · ');

/// « reste 48 min », si la vidéo est commencée et sa durée connue.
String? timeLeft(Catalog catalog, Channel video) {
  final position = catalog.positionOf(video);
  final duration = catalog.durationOf(video);
  if (position == null || duration == null || duration <= position) return null;
  return 'reste ${videoLength(duration - position)}';
}

/// Ligne d'une liste : épisode d'une série, ou vidéo de la même catégorie.
class VideoRow extends StatelessWidget {
  const VideoRow({
    super.key,
    required this.video,
    required this.onTap,
    this.poster = false,
    this.active = false,
  });

  final Channel video;
  final VoidCallback onTap;

  /// L'image est une affiche, en hauteur. Le même pour toute la liste.
  final bool poster;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final episode = catalog.library.episodeOf(video);
    final progress = catalog.progressOf(video);
    final watched = progress == null && catalog.isWatched(video);
    final duration = catalog.durationOf(video);
    final title = switch (episode) {
      null => video.name,
      Episode(:final number, title: '') => 'Épisode $number',
      Episode(:final number, :final title) => '$number. $title',
    };
    final detail =
        timeLeft(catalog, video) ??
        (duration == null ? null : videoLength(duration));
    return Material(
      color: active ? ZColors.active : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            spacing: 14,
            children: [
              Opacity(
                opacity: watched ? 0.55 : 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: poster ? 64 : 112,
                    height: poster ? 96 : 63,
                    child: VideoImage(
                      url: video.logo,
                      name: title,
                      size: poster ? 96 : 112,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (detail != null)
                      Text(
                        detail,
                        style: const TextStyle(color: ZColors.muted),
                      ),
                    if (progress != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: WatchedBar(progress),
                      ),
                  ],
                ),
              ),
              if (active)
                const Icon(Icons.graphic_eq, color: ZColors.lime)
              else if (watched)
                const Icon(
                  Icons.check,
                  color: ZColors.lime,
                  semanticLabel: 'Déjà vu',
                ),
            ],
          ),
        ),
      ),
    );
  }
}
