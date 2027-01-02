import 'package:flutter_test/flutter_test.dart';
import 'package:zappio/services/player/tracks.dart';

void main() {
  List<String> labels(List<String> names) =>
      readTracks(names.asMap()).map((t) => t.label).toList();

  test('noms de VLC en clair', () {
    expect(
      labels([
        'Track 1 - [French]',
        'VFF - [French]',
        'Track 3 - [English]',
        'Track 4',
        'Forced - [French]',
        'Track 6 - [qaa]',
        'Track 7 - [Undetermined]',
        'Track 8 - [Klingon]',
        'Track 9 - [French]',
        '[English]',
      ]),
      [
        'Français',
        'Français · VFF',
        'Anglais',
        'Piste 4',
        'Français · Forcés',
        'Version originale',
        'Piste 7',
        'Klingon',
        'Français (2)',
        'Anglais (2)',
      ],
    );
  });

  test('retrouve un choix sur une autre vidéo', () {
    final tracks = readTracks({
      5: 'Forced - [French]',
      7: 'Track 2 - [French]',
      9: 'Track 3 - [English]',
    });
    expect(matchTrack(tracks, 'Français · VFF')?.id, 7);
    expect(matchTrack(tracks, 'Français · Forcés')?.id, 5);
    expect(matchTrack(tracks, 'Allemand'), isNull);
    // Sans langue connue, un simple numéro ne correspond à rien.
    expect(matchTrack(readTracks({1: 'Track 1'}), 'Piste 2'), isNull);
  });
}
