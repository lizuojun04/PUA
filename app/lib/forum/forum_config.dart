const forumDefaultBaseUrl = 'https://forum.chimneys.ai';

const forumAuthRedirect = 'pua://forum/auth';

const forumAuthRoute = 'forum/auth';

const forumApplicationName = 'pua';

const forumScopes = ['read', 'write', 'notifications', 'session_info'];

String? normalizeForumBaseUrl(String input) {
  var text = input.trim();
  if (text.isEmpty) return null;
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty || !uri.host.contains('.') && uri.host != 'localhost') return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  final path = uri.path.endsWith('/') ? uri.path.substring(0, uri.path.length - 1) : uri.path;
  return Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null, path: path).toString();
}
