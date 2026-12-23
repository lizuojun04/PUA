import 'dart:io';

class CompanionOfflineHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, proxyHost, proxyPort) {
      final address = InternetAddress.tryParse(uri.host);
      if (proxyHost != null ||
          proxyPort != null ||
          address == null ||
          (address.address != '127.0.0.1' && address.address != '::1')) {
        return Future<ConnectionTask<Socket>>.error(
          SocketException(
            'offline companion replay refused HTTP host: ${uri.host}',
          ),
        );
      }
      return Socket.startConnect(address, uri.port);
    };
    return client;
  }
}
