import 'dart:async';
import 'dart:convert';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart' show MouseMode;
import 'mobile_terminal.dart';
import 'server.dart';
import 'terminal_connection.dart';
import 'tmux_stream.dart';

typedef ConnectionFactory =
    TerminalConnection Function(Server, HostVerifier?, String);

class TerminalHub extends ChangeNotifier {
  TerminalHub({this.connect = TerminalConnection.new});
  final ConnectionFactory connect;
  HostVerifier? verify;
  final sessions = <ShellTab>[];
  int serial = 0;
  bool disposed = false;
  int maxLines = 10000;
  double fontSize = 14;
  bool darkTerminal = true;
  void changed() {
    if (!disposed) notifyListeners();
  }

  List<ShellTab> forServer(Server? server) => sessions
      .where((s) => server == null || s.server.id == server.id)
      .toList();

  ShellTab? start(Server server) {
    if (disposed || server.removed) return null;
    final tab = ShellTab(++serial, server, this);
    sessions.add(tab);
    tab.opened = tab.retry();
    return tab;
  }

  Future<ShellTab?> add(Server server) async {
    final tab = start(server);
    await tab?.opened;
    return tab;
  }

  void remove(ShellTab tab) {
    sessions.remove(tab);
    tab.close();
    changed();
  }

  void removeServer(Server server) {
    for (final tab in forServer(server)) {
      sessions.remove(tab);
      tab.close();
    }
    changed();
  }

  @override
  void dispose() {
    disposed = true;
    for (final tab in sessions) {
      tab.close();
    }
    sessions.clear();
    super.dispose();
  }
}

enum SessionState { connecting, live, reconnecting, failed }

class ShellTab {
  ShellTab(this.id, this.server, this.hub)
    : terminal = MobileInputTerminal(maxLines: hub.maxLines) {
    terminal.onOutput = (value) => _send((shell) {
      final bytes = utf8.encode(value);
      if (_link!.paneStream) {
        if (!_rendering) tmuxInput(bytes).forEach(shell.write);
      } else {
        shell.write(bytes);
      }
    });
    terminal.onResize = (w, h, pw, ph) {
      if (w <= 0 || h <= 0) return;
      _send((shell) {
        if (_link!.paneStream) {
          shell.write(tmuxResize(w, h));
        } else {
          shell.resizeTerminal(w, h, pw, ph);
        }
      });
    };
  }
  final int id;
  final Server server;
  final TerminalHub hub;
  final MobileInputTerminal terminal;
  final _key = newSessionKey();
  late final Future<void> opened;
  SessionState state = SessionState.connecting;
  ConnectionStep step = ConnectionStep.network;
  String? error;
  bool disposed = false, _everConnected = false;
  bool get ended => state != SessionState.live;
  TerminalConnection? _link;
  SSHSession? _shell;
  bool _rendering = false;
  Timer? _timer;
  StreamSubscription<String>? _out, _err;
  final log = <String>[];
  bool get persistent => _link?.persistent ?? false;

  void _record(String text) {
    if (log.length >= 32) log.removeAt(0);
    log.add(text);
    hub.changed();
  }

  void _send(void Function(SSHSession) send) {
    final link = _link, shell = _shell;
    if (ended || link == null || shell == null) return;
    try {
      send(shell);
    } catch (_) {
      scheduleMicrotask(() => _lost(link));
    }
  }

  void _watch(TerminalConnection link) {
    _timer = Timer(const Duration(seconds: 10), () async {
      if (_link != link) return;
      try {
        await link.ping();
        if (_link == link) _watch(link);
      } catch (_) {
        _lost(link);
      }
    });
  }

  Future<void> retry() async {
    if (disposed || server.removed || _link != null) return;
    final link = _link = hub.connect(server, hub.verify, _key);
    state = _everConnected
        ? SessionState.reconnecting
        : SessionState.connecting;
    step = ConnectionStep.network;
    error = null;
    _record(
      _everConnected ? 'Reconnecting to server' : 'Opening SSH connection',
    );
    try {
      final shell = await link.open(
        (value) {
          if (_link != link) return;
          step = value;
          _record(switch (value) {
            ConnectionStep.network => 'Connecting to server',
            ConnectionStep.auth =>
              'Connected to network. Verifying SSH identity',
            ConnectionStep.shell => 'Authenticated. Preparing terminal',
            ConnectionStep.initialize =>
              link.resumed
                  ? 'Reattaching tmux session'
                  : link.persistent
                  ? 'Starting tmux session'
                  : 'Starting interactive shell',
          });
        },
        terminal.viewWidth,
        terminal.viewHeight,
      );
      if (_link != link) return;
      _shell = shell;
      if (_everConnected) {
        terminal.useMainBuffer();
        terminal.resetCursorStyle();
        if (!link.resumed || !link.paneStream) {
          terminal.setBracketedPasteMode(false);
        }
        terminal.setMouseMode(MouseMode.none);
        terminal.setReportFocusMode(false);
        terminal.setAppKeypadMode(false);
        terminal.write('\x1b[?25h\x1b[?1l\x1b[?6l\x1b[?7h\x1b[4l\x1b[r');
        if (!link.resumed) {
          terminal.write('\x1b[999;1H\r\n[Reconnected to a new shell]\r\n');
        }
      }
      if (!link.resumed && link.plainBanner.isNotEmpty) {
        terminal.write('${link.plainBanner.replaceAll('\n', '\r\n')}\r\n');
      }
      final ready = Completer<void>();
      void output(String data) {
        if (_link != link) return;
        _rendering = true;
        try {
          terminal.write(data);
        } finally {
          _rendering = false;
        }
        if (!ready.isCompleted) ready.complete();
      }

      void finished({bool intentional = false}) {
        if (_link != link) return;
        if (!ready.isCompleted) ready.complete();
        _lost(link, intentional: intentional);
      }

      void failure(Object _) => finished();
      const decode = Utf8Decoder(allowMalformed: true);
      final stdout = link.paneStream
          ? tmuxOutput(shell.stdout, resumed: link.resumed)
          : decode.bind(shell.stdout);
      _out = stdout.listen(output, onError: failure);
      _err = decode.bind(shell.stderr).listen(output, onError: failure);
      unawaited(
        shell.done.then(
          (_) => finished(intentional: shell.exitCode != null),
          onError: failure,
        ),
      );
      if (link.persistent) {
        await ready.future.timeout(const Duration(seconds: 15));
        if (_link != link) return;
      }
      state = SessionState.live;
      _everConnected = true;
      _watch(link);
      _record('Terminal ready');
    } catch (e) {
      if (_link != link) return;
      _release();
      state = SessionState.failed;
      error = switch (e) {
        SSHHostkeyError() =>
          'SSH host key rejected. Verify the server identity.',
        SSHAuthError() || SSHKeyDecodeError() =>
          'Authentication failed. Check the server credentials.',
        TimeoutException() => 'Connection timed out.',
        _ => switch (step) {
          ConnectionStep.network =>
            'Cannot reach the server. Check your connection.',
          ConnectionStep.auth => 'SSH verification or sign-in failed.',
          _ => 'Could not start the remote terminal.',
        },
      };
      _record(error!);
    }
  }

  void _lost(TerminalConnection link, {bool intentional = false}) {
    if (_link != link || disposed) return;
    final recover = !ended && !intentional && !server.removed;
    _release();
    if (recover) {
      // Only a live connection can spend an automatic retry. Errors during
      // that attempt remain on this tab until an explicit Retry.
      unawaited(retry());
    } else {
      state = SessionState.failed;
      error = intentional
          ? 'The remote shell exited.'
          : 'Connection interrupted.';
      _record(error!);
    }
  }

  void _release({bool terminate = false}) {
    final link = _link;
    _link = null;
    _shell = null;
    _timer?.cancel();
    unawaited(_out?.cancel());
    unawaited(_err?.cancel());
    _out = _err = null;
    terminal.cancelPendingPaste();
    unawaited(link?.close(terminate: terminate));
  }

  void close() {
    if (disposed) return;
    disposed = true;
    _release(terminate: true);
    terminal.onOutput = null;
    terminal.onResize = null;
  }
}
