import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/diagnostics.dart';
import '../services/player_session.dart';
import '../theme.dart';

/// Contrôle la chaîne en cours et explique ce qui bloque.
Future<void> showDiagnostic(
  BuildContext context,
  PlayerSession session,
  String version,
) {
  final channel = session.channel;
  final source = session.source;
  if (channel == null || source == null) return Future.value();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => DiagnosticView(
      channel: channel,
      source: source,
      version: version,
      check: checkStream(source),
    ),
  );
}

class DiagnosticView extends StatefulWidget {
  const DiagnosticView({
    super.key,
    required this.channel,
    required this.source,
    required this.version,
    required this.check,
  });

  final Channel channel;
  final StreamSource source;
  final String version;
  final Future<StreamCheck> check;

  @override
  State<DiagnosticView> createState() => _DiagnosticViewState();
}

class _DiagnosticViewState extends State<DiagnosticView> {
  bool _copied = false;

  Future<void> _copy(StreamCheck check) async {
    final system = await readSystemLog();
    final report = redact(
      [
        'Zappio ${widget.version} · ${Platform.operatingSystemVersion}',
        '${widget.channel.name} · ${widget.source.url}',
        '',
        check.verdict,
        ...check.steps,
        '',
        'LECTEUR',
        ...journal.lines,
        if (system.isNotEmpty) ...['', 'ANDROID ET VLC', system],
      ].join('\n'),
    );
    await Clipboard.setData(ClipboardData(text: report));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: widget.check,
    builder: (context, snapshot) {
      final check = snapshot.data;
      const detail = TextStyle(fontSize: 13, color: ZColors.muted, height: 1.4);
      const heading = TextStyle(fontSize: 16, fontWeight: FontWeight.w700);
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          const Text(
            'Diagnostic',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
          Text(
            widget.channel.name,
            style: const TextStyle(color: ZColors.muted),
          ),
          const SizedBox(height: 16),
          if (check == null)
            const Row(
              children: [
                SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
                SizedBox(width: 14),
                Expanded(child: Text('Contrôle de la chaîne…')),
              ],
            )
          else ...[
            Text(check.verdict, style: const TextStyle(fontSize: 17)),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => _copy(check),
              icon: Icon(_copied ? Icons.check : Icons.copy),
              label: Text(_copied ? 'Rapport copié' : 'Copier le rapport'),
            ),
            const SizedBox(height: 6),
            const Text(
              'Le rapport masque les identifiants d’abonnement contenus dans '
              'les adresses. Relisez-le avant de l’envoyer.',
              style: detail,
            ),
            const SizedBox(height: 16),
            const Text('Contrôle du flux', style: heading),
            for (final step in check.steps) Text(redact(step), style: detail),
          ],
          const SizedBox(height: 16),
          const Text('Lecteur', style: heading),
          for (final line in journal.lines.reversed.take(40))
            Text(redact(line), style: detail),
        ],
      );
    },
  );
}
