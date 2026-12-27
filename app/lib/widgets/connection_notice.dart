import 'package:flutter/material.dart';

/// Accessible at narrow widths and larger text sizes. No default error icon
/// or colour treatment that implies a plant was lost.
class ConnectionNotice extends StatelessWidget {
  const ConnectionNotice({
    super.key,
    required this.title,
    required this.message,
    required this.onRetry,
    this.cached = false,
  });
  final String title;
  final String message;
  final VoidCallback onRetry;
  final bool cached;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    cached ? Icons.history_outlined : Icons.cloud_off_outlined,
                    color: color.primary,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleMedium),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(message, style: theme.textTheme.bodyMedium),
              TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Повторить'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
