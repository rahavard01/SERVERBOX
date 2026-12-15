import 'package:flutter/material.dart';
import 'terminal_session.dart';

class ConnectionPanel extends StatelessWidget {
  const ConnectionPanel({super.key, required this.tab, required this.onClose});
  final ShellTab tab;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final server = tab.server;
    final failed = tab.state == SessionState.failed;
    final accent = failed ? colors.error : colors.primary;
    final heading = failed
        ? 'Connection failed'
        : tab.state == SessionState.reconnecting
        ? 'Reconnecting'
        : 'Connecting';
    final steps = [
      ('Network', '${server.host}:${server.port}', Icons.lan_outlined),
      (
        'Auth',
        server.privateKey.isEmpty ? 'Password' : 'Private key',
        Icons.key_outlined,
      ),
      ('Shell', 'PTY · xterm-256color', Icons.terminal),
      (
        'Initialize',
        tab.persistent ? 'tmux' : 'Terminal',
        Icons.play_circle_outline,
      ),
    ];
    Widget step(int index) {
      final current = index == tab.step.index;
      final complete = index < tab.step.index;
      final color = current
          ? accent
          : complete
          ? colors.primary
          : colors.onSurfaceVariant.withAlpha(145);
      final item = steps[index];
      return Row(
        children: [
          SizedBox(
            width: 28,
            child: Center(
              child: current && !failed
                  ? const SizedBox.square(
                      dimension: 17,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      complete
                          ? Icons.check_circle
                          : current
                          ? Icons.error_outline
                          : item.$3,
                      size: 20,
                      color: color,
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.$1,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: current || complete ? colors.onSurface : color,
                  ),
                ),
                Text(
                  item.$2,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            margin: const EdgeInsets.all(4),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.primaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.terminal,
                          color: colors.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              server.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 17,
                              ),
                            ),
                            Text(
                              '${server.user}@${server.host}:${server.port}',
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 28),
                  Row(
                    children: [
                      Icon(
                        failed ? Icons.cloud_off : Icons.sync,
                        color: accent,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          heading,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 20,
                            color: accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (failed)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(tab.error ?? 'Connection interrupted.'),
                    ),
                  for (var i = 0; i < steps.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: step(i),
                    ),
                  const Divider(height: 26),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    shape: const Border(),
                    collapsedShape: const Border(),
                    title: Text(
                      'Connection logs (${tab.log.length})',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    children: [
                      for (final line in tab.log)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            line,
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      TextButton(
                        onPressed: onClose,
                        child: const Text('Close'),
                      ),
                      if (failed)
                        FilledButton.icon(
                          onPressed: tab.retry,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
