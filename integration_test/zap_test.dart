// Essai provisoire : combien de temps l'écran se fige en changeant de chaîne.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:integration_test/integration_test.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/player_session.dart';

Channel channel(String name, String url) => Channel(
  name: name,
  sources: [StreamSource(name: name, url: Uri.parse(url))],
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('changements de chaîne', timeout: const Timeout(Duration(minutes: 12)), (
    tester,
  ) async {
    final session = PlayerSession(onOpened: (_) {});
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListenableBuilder(
          listenable: session,
          builder: (context, _) => switch (session.controller) {
            null => const SizedBox(),
            final controller => VlcPlayer(
              key: ObjectKey(controller),
              controller: controller,
              aspectRatio: 16 / 9,
            ),
          },
        ),
      ),
    );

    // Le plus long silence, de Flutter et du fil principal d'Android.
    var worst = 0, worstMain = 0, waiting = false;
    final watch = Stopwatch()..start(), asked = Stopwatch();
    final timer = Timer.periodic(const Duration(milliseconds: 20), (_) {
      if (watch.elapsedMilliseconds > worst) worst = watch.elapsedMilliseconds;
      watch.reset();
      if (waiting) {
        if (asked.elapsedMilliseconds > worstMain) {
          worstMain = asked.elapsedMilliseconds;
        }
        return;
      }
      waiting = true;
      asked
        ..reset()
        ..start();
      const MethodChannel('zappio/device').invokeMethod<bool>('isTv').then((_) {
        waiting = false;
        if (asked.elapsedMilliseconds > worstMain) {
          worstMain = asked.elapsedMilliseconds;
        }
      });
    });
    Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

    /// Passe de [from] à [to], et attend l'image.
    Future<void> zap(String name, Channel from, Channel to, int before) async {
      session.open(from);
      await wait(before);
      worst = worstMain = 0;
      final start = DateTime.now();
      session.open(to);
      while (!session.started &&
          DateTime.now().difference(start).inSeconds < 60) {
        await wait(50);
      }
      final delay = DateTime.now().difference(start).inMilliseconds;
      final started = session.started;
      await wait(4000);
      // ignore: avoid_print
      print(
        'MESURE $name : fige Flutter $worst ms, Android $worstMain ms, '
        'image ${started ? 'apres $delay ms' : 'JAMAIS'}, '
        'toujours en lecture ${session.isPlaying}',
      );
    }

    const host = 'http://10.0.2.2';
    final a = channel('A', '$host:8000/a.ts'), b = channel('B', '$host:8000/b.ts');
    await zap('demarrage', a, b, 8000);
    await zap('normal 1', b, a, 6000);
    await zap('normal 2', a, b, 6000);
    await zap('serveur muet', channel('M', '$host:8001/m.ts'), a, 3000);
    await zap('flux coupe', channel('C', '$host:8002/c.ts'), b, 6000);
    await zap('nom introuvable', channel('N', 'http://chaine-lente.example.com/n.ts'), a, 2500);
    await zap('nom introuvable hls', channel('H', 'https://autre-lente.example.org/n.m3u8'), b, 2500);
    for (var i = 0; i < 8; i++) {
      session.open(i.isEven ? a : b);
      await wait(350);
    }
    await zap('apres 8 changements rapides', b, a, 350);
    timer.cancel();
    session.close();
    await wait(3000);
  });
}
