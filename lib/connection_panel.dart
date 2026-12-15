import 'package:flutter/material.dart';
import 'terminal_session.dart';

class ConnectionPanel extends StatelessWidget {
  const ConnectionPanel({super.key, required this.tab, required this.onClose});
  final ShellTab tab;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    // The terminal stays dark even when the workspace uses the light theme.
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark
        ? theme
        : ThemeData(
            brightness: Brightness.dark,
            colorSchemeSeed: const Color(0xff54b9ff),
            useMaterial3: true,
            textButtonTheme: theme.textButtonTheme,
            filledButtonTheme: theme.filledButtonTheme,
          );
    final colors = dark.colorScheme;
    final server = tab.server;
    final failed = tab.state == SessionState.failed;
    final connected = tab.state == SessionState.live;
    const success = Color(0xff38d4a5);
    const failure = Color(0xffff706e);
    final accent = failed
        ? failure
        : connected
        ? success
        : colors.primary;
    final heading = switch (tab.state) {
      SessionState.connecting => 'Connecting',
      SessionState.reconnecting => 'Reconnecting',
      SessionState.live => 'Connected',
      SessionState.failed => 'Connection failed',
    };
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
      final complete = connected || index < tab.step.index;
      final current = !connected && index == tab.step.index;
      final pending = colors.onSurfaceVariant.withAlpha(145);
      final item = steps[index];
      final status = complete
          ? 'Complete'
          : current
          ? (failed ? 'Failed' : 'In progress')
          : 'Pending';
      final last = index == steps.length - 1;
      return Stack(
        children: [
          if (!last)
            PositionedDirectional(
              start: 13,
              top: 24,
              bottom: 2,
              width: 2,
              child: ColoredBox(
                color: colors.outlineVariant,
                child: TweenAnimationBuilder<double>(
                  duration: complete && !MediaQuery.disableAnimationsOf(context)
                      ? const Duration(milliseconds: 180)
                      : Duration.zero,
                  tween: Tween(end: complete ? 1 : 0),
                  builder: (_, progress, child) => FractionallySizedBox(
                    alignment: Alignment.topCenter,
                    heightFactor: progress,
                    child: child,
                  ),
                  child: ColoredBox(
                    key: ValueKey('step-line-$index'),
                    color: success,
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.only(bottom: last ? 0 : 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  label: '${item.$1}: $status',
                  child: SizedBox(
                    width: 28,
                    height: 22,
                    child: Center(
                      child: current && !failed
                          ? SizedBox.square(
                              dimension: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colors.primary,
                              ),
                            )
                          : Icon(
                              complete
                                  ? Icons.check_circle
                                  : current
                                  ? Icons.cancel
                                  : item.$3,
                              size: 20,
                              color: complete
                                  ? success
                                  : current
                                  ? failure
                                  : pending,
                            ),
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
                          color: current || complete
                              ? colors.onSurface
                              : pending,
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
            ),
          ),
        ],
      );
    }

    return Theme(
      data: dark,
      child: DefaultTextStyle(
        style: dark.textTheme.bodyMedium!,
        child: Center(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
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
                          failed
                              ? Icons.cloud_off
                              : connected
                              ? Icons.check_circle
                              : Icons.sync,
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
                    const SizedBox(height: 14),
                    for (var i = 0; i < steps.length; i++) step(i),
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
      ),
    );
  }
}
