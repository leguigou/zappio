import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../services/sync/device_link.dart';
import '../theme.dart';
import 'tv_widgets.dart';

/// QR code et code à taper à gauche, marche à suivre à droite.
class TvConnectPage extends StatefulWidget {
  const TvConnectPage({super.key, required this.link});

  final TvLink link;

  static Future<void> open(BuildContext context, TvLink link) => Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => TvConnectPage(link: link)),
  );

  @override
  State<TvConnectPage> createState() => _TvConnectPageState();
}

class _TvConnectPageState extends State<TvConnectPage> {
  @override
  void initState() {
    super.initState();
    widget.link.offer();
  }

  @override
  void dispose() {
    widget.link.stopOffer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Padding(
      padding: tvMargin,
      child: ListenableBuilder(
        listenable: widget.link,
        builder: (context, _) => Row(
          spacing: 56,
          children: [
            SizedBox(width: 280, child: _buildCode()),
            Expanded(child: _buildSteps(context)),
          ],
        ),
      ),
    ),
  );

  Widget _buildCode() {
    final link = widget.link;
    if (link.isLinked) {
      return const Icon(Icons.check_circle, size: 160, color: ZColors.lime);
    }
    final code = link.code;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 20,
      children: [
        Container(
          width: 260,
          height: 260,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
          ),
          child: link.invite == null
              ? const Center(
                  child: CircularProgressIndicator(color: Colors.black),
                )
              : CustomPaint(painter: _QrPainter('${link.invite}')),
        ),
        Text(
          code == null
              ? '··· ···'
              : '${code.substring(0, 3)} ${code.substring(3)}',
          style: const TextStyle(
            fontSize: 44,
            fontWeight: FontWeight.w800,
            letterSpacing: 4,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _buildSteps(BuildContext context) {
    final link = widget.link;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 18,
      children: [
        TvTitle(
          link.isLinked ? 'Téléphone connecté' : 'Connecter mon téléphone',
        ),
        if (link.isLinked)
          Text(
            link.receivedAt == null
                ? 'Réception de vos sources et de vos favoris…'
                : 'Vos sources, vos favoris et vos vidéos commencées sont sur '
                      'cette télé. Favoris et vidéos se suivront ensuite sur '
                      'les deux appareils.',
            style: const TextStyle(fontSize: 18),
          )
        else ...[
          const _Step(1, 'Prenez le téléphone où Zappio est installé.'),
          const _Step(2, 'Scannez le QR code avec l’appareil photo.'),
          const _Step(
            null,
            'Ou, dans Zappio : Réglages, « Connecter une télé », puis tapez '
            'les six chiffres.',
          ),
          const _Step(3, 'Acceptez sur le téléphone. La télé fait le reste.'),
        ],
        if (link.error case final error?)
          Text(
            error,
            style: const TextStyle(fontSize: 16, color: ZColors.danger),
          ),
        const SizedBox(height: 6),
        TvPill(
          text: link.isLinked ? 'Terminer' : 'Annuler',
          autofocus: true,
          onTap: () => Navigator.pop(context),
        ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.number, this.text);

  final int? number;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 16,
    children: [
      SizedBox(
        width: 36,
        height: 36,
        child: number == null
            ? null
            : DecoratedBox(
                decoration: const BoxDecoration(
                  color: ZColors.active,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Text(
                    '$number',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: ZColors.lime,
                    ),
                  ),
                ),
              ),
      ),
      Expanded(child: Text(text, style: const TextStyle(fontSize: 18))),
    ],
  );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.text);

  final String text;

  @override
  void paint(Canvas canvas, Size size) {
    final image = QrImage(
      QrCode(
        payload: QrPayload.fromString(text),
        errorCorrectLevel: QrErrorCorrectLevel.medium,
      ),
    );
    final side = size.shortestSide / image.moduleCount;
    // D'un seul tenant : des carrés séparés laisseraient de fins traits clairs.
    final dark = Path();
    for (var y = 0; y < image.moduleCount; y++) {
      for (var x = 0; x < image.moduleCount; x++) {
        if (image.isDark(y, x)) {
          dark.addRect(Rect.fromLTWH(x * side, y * side, side, side));
        }
      }
    }
    canvas.drawPath(
      dark,
      Paint()
        ..color = Colors.black
        ..isAntiAlias = false,
    );
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => text != oldDelegate.text;
}
