import 'dart:async';
import 'dart:math';
import 'package:dartssh2/dartssh2.dart';
import 'server.dart';
import 'terminal_login.dart';
import 'tmux_stream.dart';

enum ConnectionStep { network, auth, shell, initialize }

typedef HostVerifier = Future<bool> Function(Server, String);

String newSessionKey() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// A tab owns its transport. Neither Overview nor another tab can block
/// recovery, close the underlying client, or consume its keepalive response.
class TerminalConnection {
  TerminalConnection(this.server, this.verify, String key)
    : _socket = 'serverbox-$key' {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(key)) {
      throw ArgumentError('Invalid session ID');
    }
  }
  final Server server;
  final HostVerifier? verify;
  final String _socket;
  SSHClient? _client;
  SSHSession? _session;
  bool _closed = false;
  bool persistent = false;
  bool resumed = false;
  bool paneStream = false;
  String _banner = '';
  String get plainBanner => persistent ? '' : loginNotice(_banner);

  void _check() {
    if (_closed || server.removed) throw StateError('Terminal cancelled');
  }

  Future<SSHSession> open(
    void Function(ConnectionStep) step,
    int width,
    int height,
  ) async {
    _check();
    final client = await server.connectTerminal(
      verify: verify == null ? null : (key) => verify!(server, key),
      cancelled: () => _closed,
      onBanner: (text) {
        if (!_closed && _banner.length + text.length <= 8192) _banner += text;
      },
      onClient: (client) {
        _client = client;
        step(ConnectionStep.auth);
      },
    );
    _check();
    step(ConnectionStep.shell);
    final pty = SSHPtyConfig(width: width, height: height);
    // No profile data is interpolated. A private tmux socket per tab also
    // isolates status, mouse and alternate-screen settings from user sessions.
    const limit = Duration(seconds: 15);
    final tmux = 'tmux -L $_socket -f /dev/null';
    try {
      final setup = await client
          .runWithResult(
            'command -v tmux >/dev/null 2>&1 || exit 1; '
            'tmux -V; '
            'if $tmux has-session -t terminal 2>/dev/null; then exit 10; fi; '
            '${newPaneCommand(tmux, width, height, _banner)}'
            r'\; set-environment -gu SB_PREVIOUS_LOGIN '
            r'\; set-option -g status off '
            r'\; set-option -g mouse off '
            r'\; set-option -g prefix None '
            r"\; set-option -as terminal-overrides ',xterm*:smcup@:rmcup@' "
            r'\; set-option -s escape-time 10',
          )
          .timeout(limit);
      resumed = setup.exitCode == 10;
      persistent = resumed || setup.exitCode == 0;
      final version = RegExp(
        r'^tmux (\d+)\.(\d+)',
        multiLine: true,
      ).firstMatch(String.fromCharCodes(setup.stdout));
      if (persistent && version != null) {
        final major = int.parse(version[1]!);
        paneStream = major > 3 || (major == 3 && int.parse(version[2]!) >= 2);
      }
    } on SSHChannelRequestError {
      // A server can allow interactive shells but disallow exec requests.
    }
    _check();
    final shell =
        await (paneStream
                ? client.execute(
                    tmuxAttach(tmux, width, height, resumed: resumed),
                  )
                : persistent
                ? client.execute(
                    'exec $tmux attach-session -d -t terminal '
                    r'\; wait-for -S serverbox-ready',
                    pty: pty,
                  )
                : client.shell(pty: pty))
            .timeout(limit);
    if (_closed || server.removed) {
      shell.close();
      throw StateError('Terminal cancelled');
    }
    _session = shell;
    step(ConnectionStep.initialize);
    return shell;
  }

  Future<void> ping() => _client!.ping().timeout(const Duration(seconds: 10));

  Future<void> close({bool terminate = false}) async {
    if (_closed) return;
    _closed = true;
    final client = _client;
    if (client == null) return;
    try {
      if (terminate && persistent && !client.isClosed) {
        await client
            .run('tmux -L $_socket kill-session -t terminal')
            .timeout(const Duration(seconds: 3));
      }
    } catch (_) {
      // Transport may already be gone. Never retry a close on another client.
    } finally {
      _session?.close();
      client.socket.destroy();
      await client.close().catchError((Object _) {});
    }
  }
}
