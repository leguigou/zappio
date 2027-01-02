import 'package:material_ui/material_ui.dart';

import '../services/catalog/playlist_repository.dart';
import '../scope.dart';
import '../services/device.dart';

/// Demande une confirmation. `false` si l'on renonce.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            // La télécommande part du choix sans conséquence.
            autofocus: context.isTv,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Demande un texte, ou renvoie `null` si l'on renonce. [check] dit ce qui ne
/// va pas dans la réponse, que l'on peut alors corriger.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  String? hint,
  int? maxLength,
  bool url = false,
  String? Function(String text)? check,
}) async {
  if (!context.isTv) {
    return showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(
        title: title,
        action: action,
        initial: initial,
        hint: hint,
        maxLength: maxLength,
        url: url,
        check: check,
      ),
    );
  }
  String? text = initial, error;
  do {
    text = await askOnTv(
      title: title,
      action: action,
      initial: text!,
      hint: hint,
      error: error,
      url: url,
    );
    error = text == null ? null : check?.call(text);
  } while (error != null);
  return text;
}

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.action,
    required this.initial,
    required this.hint,
    required this.maxLength,
    required this.url,
    required this.check,
  });

  final String title;
  final String action;
  final String initial;
  final String? hint;
  final int? maxLength;
  final bool url;
  final String? Function(String text)? check;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    final error = widget.check?.call(text);
    if (error != null) return setState(() => _error = error);
    if (text.isNotEmpty) Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: widget.maxLength,
      keyboardType: widget.url ? TextInputType.url : null,
      autocorrect: !widget.url,
      textCapitalization: widget.url
          ? TextCapitalization.none
          : TextCapitalization.sentences,
      decoration: InputDecoration(
        hintText: widget.hint,
        errorText: _error,
        errorMaxLines: 3,
      ),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.action)),
    ],
  );
}

/// Exécute un chargement et affiche son éventuel échec.
Future<void> runLoading(
  BuildContext context,
  Future<void> Function() action, {
  String failure = 'La playlist n’a pas pu être chargée.',
}) async {
  final messenger = ScaffoldMessenger.of(context);
  String error;
  try {
    return await action();
  } on PlaylistException catch (e) {
    error = e.message;
  } on Exception catch (e) {
    debugPrint('Échec de chargement : $e');
    error = failure;
  }
  if (messenger.mounted) {
    messenger.showSnackBar(SnackBar(content: Text(error)));
  }
}
