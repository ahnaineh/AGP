import 'package:agp_agent/agp_agent.dart' show WebSource;
import 'package:flutter/material.dart';

import '../../integrations/transport.dart' show openIntegrationUrl;
import '../theme/agp_theme_tokens.dart';

/// Opens a web citation in the default browser (Windows and Linux). A
/// failure shows a short message instead of throwing.
Future<void> openWebSource(
  BuildContext context,
  WebSource source, {
  Future<void> Function(Uri) open = openIntegrationUrl,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await open(source.url);
  } on Object {
    messenger?.showSnackBar(
      SnackBar(content: Text('Could not open ${source.domain}.')),
    );
  }
}

/// "From the web": the pages an answer cites, each a link with its domain.
/// Set apart from meeting citations; clicking opens the browser.
class WebSourcesList extends StatelessWidget {
  const WebSourcesList({
    super.key,
    required this.sources,
    required this.onOpen,
  });

  final List<WebSource> sources;
  final ValueChanged<WebSource> onOpen;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return Column(
      key: const ValueKey('web-sources'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.public, size: 14, color: tokens.info),
            const SizedBox(width: 6),
            Text(
              'From the web · not from your meetings',
              style: small?.copyWith(color: tokens.textMuted),
            ),
          ],
        ),
        SizedBox(height: tokens.spaceXs),
        Wrap(
          spacing: tokens.spaceSm,
          runSpacing: tokens.spaceXs,
          children: [
            for (final source in sources)
              Tooltip(
                message: source.url.toString(),
                child: Semantics(
                  link: true,
                  label: 'Web source ${source.domain}',
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: () => onOpen(source),
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: source.domain,
                                style: TextStyle(
                                  color: tokens.info,
                                  fontWeight: FontWeight.w600,
                                  decoration: TextDecoration.underline,
                                  decorationColor: tokens.info.withValues(
                                    alpha: .5,
                                  ),
                                ),
                              ),
                              if (source.title.isNotEmpty)
                                TextSpan(
                                  text: ' · ${source.title}',
                                  style: TextStyle(color: tokens.textMuted),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: small,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
