import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/device_link.dart';
import '../theme.dart';
import '../widgets/choice_sheet.dart';

/// Demande le code de la télé, ou l'accord de l'utilisateur s'il vient de
/// scanner son QR code.
Future<void> connectTv(
  BuildContext context,
  PhoneLink link, [
  LinkInvite? invite,
]) async {
  final messenger = ScaffoldMessenger.of(context);
  final connected = await showDialog<bool>(
    context: context,
    builder: (_) => _ConnectDialog(link: link, invite: invite),
  );
  if (connected == true && messenger.mounted) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Télé connectée. Elle se met à jour.')),
    );
  }
}

/// Ajouter une télé, ou rompre le lien avec celles déjà connectées.
Future<void> showTvs(BuildContext context, PhoneLink link) => showChoiceSheet(
  context,
  (_) => [
    SheetHeading(
      link.count > 1 ? '${link.count} télés connectées' : 'Télé connectée',
      'Sources, favoris et vidéos commencées',
    ),
    SheetChoice(
      title: 'Connecter une autre télé',
      selected: false,
      onTap: () => connectTv(context, link),
    ),
    SheetChoice(
      title: 'Déconnecter',
      subtitle: 'La télé garde ce qu’elle a déjà reçu',
      selected: false,
      onTap: link.disconnect,
    ),
  ],
);

class _ConnectDialog extends StatefulWidget {
  const _ConnectDialog({required this.link, this.invite});

  final PhoneLink link;
  final LinkInvite? invite;

  @override
  State<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends State<_ConnectDialog> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final invite = widget.invite ?? (code: _code.text, key: null);
    if (invite.code.length != 6) {
      setState(() => _error = 'Le code a six chiffres.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.link.connect(invite);
      if (mounted) Navigator.pop(context, true);
    } on LinkException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scanned = widget.invite != null;
    return AlertDialog(
      title: Text(scanned ? 'Connecter cette télé ?' : 'Connecter une télé'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Text(
              scanned
                  ? 'Continuez seulement si vous venez de scanner le QR code '
                        'de votre télé.'
                  : 'Sur la télé, ouvrez Réglages, puis « Connecter mon '
                        'téléphone ». Scannez le QR code avec l’appareil '
                        'photo, ou tapez ici les six chiffres.',
            ),
            if (!scanned)
              TextField(
                controller: _code,
                autofocus: true,
                enabled: !_busy,
                maxLength: 6,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 30, letterSpacing: 8),
                decoration: const InputDecoration(
                  hintText: '000000',
                  counterText: '',
                ),
                onSubmitted: (_) => _connect(),
              ),
            const Text(
              'Elle recevra les adresses de vos sources (identifiants '
              'compris), vos favoris et vos vidéos commencées. Ceux de la '
              'télé arriveront aussi ici. Les playlists importées depuis un '
              'fichier restent sur ce téléphone.',
              style: TextStyle(fontSize: 14, color: ZColors.muted),
            ),
            if (_error case final error?)
              Text(error, style: const TextStyle(color: ZColors.danger)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _busy ? null : _connect,
          child: Text(_busy ? 'Connexion…' : 'Connecter'),
        ),
      ],
    );
  }
}
