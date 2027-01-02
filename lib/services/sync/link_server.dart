import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Serveur qui met en relation un téléphone et une télé.
final linkServer = Uri.parse('https://zappio.deloffre.fr');

/// Échec, avec un message affichable tel quel.
class LinkException implements Exception {
  const LinkException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// L'autre appareil a rompu le lien.
class Unlinked implements Exception {}

/// Ce que dit le QR code de la télé : son code, et sa clé, que le serveur ne
/// peut alors pas remplacer par une autre.
typedef LinkInvite = ({String code, String? key});

/// Lit l'adresse d'un QR code, ou `null` si elle ne vient pas d'une télé.
LinkInvite? parseInvite(Uri link) {
  final isPage =
      link.host == linkServer.host &&
      link.path.replaceAll('/', '') == 'connexion';
  if (!isPage && !(link.isScheme('zappio') && link.host == 'connexion')) {
    return null;
  }
  final match = RegExp(r'^(\d{6})(?:\.([\w-]{43}))?$')
      .firstMatch(link.fragment);
  return match == null ? null : (code: match[1]!, key: match[2]);
}

/// Les demandes au serveur.
class LinkServer {
  LinkServer(this._client, this._url);

  final http.Client _client;
  final Uri _url;

  Future<Map<String, dynamic>> send(
    String method,
    String path, {
    String? token,
    Map<String, Object?>? body,
  }) async {
    final request = http.Request(method, Uri.parse('$_url/sync/$path'));
    if (token != null) request.headers['X-Sync-Token'] = token;
    if (body != null) request.body = jsonEncode(body);
    final http.Response response;
    final Map<String, dynamic> json;
    try {
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 20));
      json =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    } on Object {
      throw const LinkException(
        'Le serveur de Zappio ne répond pas. Vérifiez la connexion.',
      );
    }
    if (response.statusCode < 300) return json;
    if (json['error'] == 'lien rompu') throw Unlinked();
    throw LinkException(switch (response.statusCode) {
      429 => 'Trop d’essais. Réessayez dans un quart d’heure.',
      404 when path == 'claim' && json['error'] != 'route inconnue' =>
        'Ce code n’est pas ou plus valable. Regardez celui de la télé.',
      _ => 'Le serveur de Zappio a refusé (code ${response.statusCode}).',
    });
  }

  /// Rompt [link], sans insister : l'autre appareil n'y accédera plus de toute
  /// façon d'ici.
  Future<void> forget(Map<dynamic, dynamic> link) async {
    try {
      await send(
        'DELETE',
        link['id'] as String,
        token: link['token'] as String,
      );
    } on Exception catch (e) {
      debugPrint('Rupture du lien : $e');
    }
  }
}
