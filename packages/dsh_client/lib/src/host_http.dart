import 'dart:io';

bool isLoopbackHost(Uri uri) => uri.host == 'localhost' || InternetAddress.tryParse(uri.host)?.isLoopback == true;

HttpClient hostHttpClient(Uri address) {
  final client = HttpClient();
  if (HttpOverrides.current == null && isLoopbackHost(address)) {
    client.findProxy = (_) => 'DIRECT';
  }
  return client;
}
