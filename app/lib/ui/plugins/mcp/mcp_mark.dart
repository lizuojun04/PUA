import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../state/mcp_registry.dart';
import '../official_connectors.dart';

class McpMark extends StatelessWidget {
  const McpMark(this.entry, {super.key});
  final McpListing entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brand = OfficialConnector.values.where((c) => entry.id.startsWith('@${c.id}/')).firstOrNull;
    if (brand != null) return ConnectorMark(asset: brand.mark);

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
