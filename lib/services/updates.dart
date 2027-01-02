import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// Une version publiée sur le dépôt.
@immutable
class AppUpdate {
  const AppUpdate({
    required this.code,
    required this.name,
    required this.size,
    required this.sha256,
  });

  /// Lève une [FormatException] ou une [TypeError] si le contenu est invalide.
  factory AppUpdate.fromJson(Map<String, dynamic> json, Uri apk) {
    final update = AppUpdate(
      code: json['versionCode'] as int,
      name: json['versionName'] as String,
      size: json['size'] as int,
      sha256: (json['sha256'] as String).toLowerCase(),
    );
    if (json['apkUrl'] != '$apk' ||
        update.size <= 0 ||
        update.size > Updates.maxSize ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(update.sha256)) {
      throw const FormatException('Version annoncée invalide');
    }
    return update;
  }

  final int code;
  final String name;
  final int size;
  final String sha256;
}

enum UpdateStatus { none, available, downloading, ready }

/// Mises à jour de l'application depuis son dépôt d'APK.
///
/// Rien n'est téléchargé sans l'accord de l'utilisateur, et Android demande
/// toujours sa confirmation. Il refuse aussi un APK signé avec une autre clé.
class Updates extends ChangeNotifier {
  Updates({
    required this.directory,
    required this.installedCode,
    required this.installedName,
    Uri? depot,
    http.Client? client,
  }) : depot = depot ?? phoneDepot,
       _client = client ?? http.Client();

  static final phoneDepot = Uri.parse('https://zappio.deloffre.fr/apk');

  /// L'APK des télés est à part : souvent en 32 bits.
  static final tvDepot = Uri.parse('https://zappio.deloffre.fr/tele');
  static const maxSize = 200 * 1024 * 1024;
  static const _channel = MethodChannel('zappio/updates');

  /// Dossier réservé aux mises à jour, vidé quand il ne sert plus. Android
  /// n'y donne accès à l'installateur que s'il s'appelle « updates »
  /// (`res/xml/update_paths.xml`).
  final Directory directory;
  final int installedCode;
  final String installedName;

  /// Où chercher les nouvelles versions.
  final Uri depot;
  Uri get apk => Uri.parse('$depot/latest.apk');
  final http.Client _client;

  AppUpdate? _update;
  UpdateStatus _status = UpdateStatus.none;
  double _progress = 0;
  String? _error;
  bool _dismissed = false;
  bool _checking = false;
  bool _disposed = false;

  AppUpdate? get update => _update;
  UpdateStatus get status => _status;

  /// Part téléchargée, entre 0 et 1.
  double get progress => _progress;
  String get progressLabel => 'Téléchargement : ${(progress * 100).round()} %';

  /// Dernier échec de téléchargement ou d'installation.
  String? get error => _error;

  /// Faut-il la proposer sur l'accueil ?
  bool get shouldOffer => _status != UpdateStatus.none && !_dismissed;

  File get _file => File('${directory.path}/zappio-${_update!.code}.apk');

  /// Cherche une version plus récente. Lève une exception sans réseau ou si
  /// le dépôt répond mal.
  Future<void> check() async {
    if (_checking || _status == UpdateStatus.downloading) return;
    _checking = true;
    try {
      final response = await _client
          .get(Uri.parse('$depot/latest.json'))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw HttpException('code ${response.statusCode}');
      }
      final AppUpdate latest;
      try {
        latest = AppUpdate.fromJson(
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
          apk,
        );
      } on TypeError {
        throw const FormatException('Version annoncée incomplète');
      }
      _error = null;
      if (latest.code <= installedCode) {
        _update = null;
        _status = UpdateStatus.none;
        if (await directory.exists()) await directory.delete(recursive: true);
      } else {
        _update = latest;
        _status = await _isIntact()
            ? UpdateStatus.ready
            : UpdateStatus.available;
      }
    } finally {
      _checking = false;
      _notify();
    }
  }

  /// Annule un « Plus tard ».
  void offerAgain() => _dismissed = false;

  void dismiss() {
    _dismissed = true;
    _notify();
  }

  /// Télécharge si besoin, puis ouvre l'installateur d'Android.
  Future<void> install() async {
    if (_update == null || _status == UpdateStatus.downloading) return;
    _dismissed = false;
    _error = null;
    try {
      // Android peut vider ce dossier à tout moment : on revérifie.
      if (!await _isIntact()) await _download();
      _status = UpdateStatus.ready;
      _notify();
      final opened = await _channel.invokeMethod<bool>('install', _file.path);
      if (opened == false) {
        _error =
            'Autorisez Zappio à installer des applications, puis '
            'choisissez « Installer ».';
      }
    } on PlatformException catch (e) {
      debugPrint('Mise à jour : $e');
      _error = 'L’installation n’a pas pu s’ouvrir.';
    } on Exception catch (e) {
      debugPrint('Mise à jour : $e');
      _status = UpdateStatus.available;
      _error = 'Le téléchargement a échoué. Réessayez.';
    }
    _notify();
  }

  Future<void> _download() async {
    final update = _update!;
    _status = UpdateStatus.downloading;
    _progress = 0;
    _notify();
    if (await directory.exists()) await directory.delete(recursive: true);
    await directory.create(recursive: true);

    final response = await _client
        .send(http.Request('GET', apk))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('code ${response.statusCode}');
    }
    final output = _file.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 30),
      )) {
        received += chunk.length;
        if (received > update.size) {
          throw const FormatException('Fichier trop gros');
        }
        output.add(chunk);
        final progress = received / update.size;
        if (progress - _progress >= 0.01) {
          _progress = progress;
          _notify();
          // Laisse l'écriture suivre un réseau rapide.
          await output.flush();
        }
      }
    } finally {
      await output.close();
    }
    if (!await _isIntact()) {
      throw const FormatException('Fichier différent de celui annoncé');
    }
  }

  /// Le fichier est-il exactement celui que le dépôt annonce ?
  Future<bool> _isIntact() async {
    final file = _file;
    if (!await file.exists() || await file.length() != _update!.size) {
      return false;
    }
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString() == _update!.sha256;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
