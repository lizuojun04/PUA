import 'dart:io';

bool isLoopbackHost(Uri uri) => uri.host == 'localhost' || InternetAddress.tryParse(uri.host)?.isLoopback == true;

/// A local Host or tunnel belongs to this machine even if HTTP_PROXY is set.
/// Keep its credentials off the proxy and let it start before the proxy does.
HttpClient hostHttpClient(Uri address) {
  final client = HttpClient();
  if (HttpOverrides.current == null && isLoopbackHost(address)) {
    client.findProxy = (_) => 'DIRECT';
  }
  return client;
}
