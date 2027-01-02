import 'package:http/http.dart' as http;

import '../../models/channel.dart';

/// Une demande présentée comme VLC la ferait : certains sites n'acceptent que
/// le lecteur, ou la page, que la playlist indique.
http.Request streamRequest(StreamSource source, Uri url) =>
    http.Request('GET', url)
      ..headers['User-Agent'] = source.userAgent ?? 'VLC/3.0.21 LibVLC/3.0.21'
      ..headers.addAll({'Referer': ?source.referrer});

/// Envoie cette demande, et refuse toute réponse autre que « 200 ».
Future<http.StreamedResponse> sendStreamRequest(
  http.Client client,
  StreamSource source,
  Uri url,
  Duration timeout,
) async {
  final response = await client
      .send(streamRequest(source, url))
      .timeout(timeout);
  if (response.statusCode != 200) {
    response.stream.listen(null).cancel().ignore();
    throw http.ClientException('code ${response.statusCode}', url);
  }
  return response;
}
