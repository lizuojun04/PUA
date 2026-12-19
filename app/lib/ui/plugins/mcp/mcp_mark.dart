import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../state/mcp_registry.dart';
import '../official_connectors.dart';

// Bundled marks are available offline, including for servers added in chat.
Widget? connectorLogo(String name, {String? package}) {
  for (final id in [name, ?package]) {
    final known = OfficialConnector.values.where((c) => id == c.packageName || id.startsWith('@${c.id}/')).firstOrNull;
    if (known != null) return ConnectorMark(asset: known.mark);
    final brand = switch (id.toLowerCase().replaceAll('_', '-')) {
      'xiaohongshu-mcp' || 'xiaohongshu' => ('xiaohongshu', const Color(0xFFFF2442)),
      'weixin-search-mcp' => ('wechat', const Color(0xFF07B567)),
      _ => null,
    };
    if (brand == null) continue;
    return Container(
      key: ValueKey('mcp-logo-${brand.$1}'),
      width: 36,
      height: 36,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(color: brand.$2, borderRadius: BorderRadius.circular(9)),
      child: SvgPicture.asset(
        'assets/connectors/${brand.$1}.svg',
        colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
      ),
    );
  }
  return null;
}

class McpMark extends StatelessWidget {
  const McpMark(this.entry, {super.key});
  final McpListing entry;

  @override
  Widget build(BuildContext context) {
    if (connectorLogo(entry.id) case final logo?) return logo;
    final scheme = Theme.of(context).colorScheme;
    final title = entry.title.replaceFirst(RegExp(r'^[@\s]+'), '');
    final fallback = Center(
      child: Text(
        title.isEmpty ? '?' : title.characters.first.toUpperCase(),
        style: Theme.of(context).textTheme.titleMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w600),
      ),
    );
    final icon = entry.icon(dark: scheme.brightness == Brightness.dark);
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: ColoredBox(
        color: scheme.primaryContainer.withValues(alpha: .4),
        child: SizedBox.square(
          dimension: 34,
          child: icon == null
              ? fallback
              : icon.svg
              ? SvgPicture.network(
                  icon.url,
                  fit: BoxFit.contain,
                  placeholderBuilder: (_) => fallback,
                  errorBuilder: (_, _, _) => fallback,
                )
              : Image.network(icon.url, fit: BoxFit.contain, cacheWidth: 96, errorBuilder: (_, _, _) => fallback),
        ),
      ),
    );
  }
}
