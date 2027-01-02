import 'package:shared_preferences/shared_preferences.dart';

/// Vrai si [date] remonte à [age] ou plus, ou est inconnue. Une date dans le
/// futur, après un changement d'heure, ne doit pas bloquer une actualisation.
bool isOlder(DateTime? date, Duration age, DateTime now) =>
    date == null || now.difference(date).abs() >= age;

extension StoredDate on SharedPreferences {
  /// La date enregistrée sous [key], en millisecondes.
  DateTime? getDate(String key) => switch (getInt(key)) {
    final date? => DateTime.fromMillisecondsSinceEpoch(date),
    _ => null,
  };
}
