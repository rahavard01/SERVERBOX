import 'dart:async';
import 'dart:math' as math;
import 'package:xterm/xterm.dart';

/// GNU Readline 8.1/8.2 can emit an invalid redisplay when accepting a
/// multiline bracketed paste, especially when it crosses the screen edge.
/// Do not reinterpret CR globally: it is required by real terminal apps.
///
/// Only an unchanged paste with a verified complete echo and subsequent
/// matching redundant redraw qualifies. No bytes sent to SSH are changed.
/// All output after Readline disables bracketed paste is passed through
/// verbatim. Unknown sequences, editing, resize and timeout fall back.
class ReadlinePasteGuard {
  ReadlinePasteGuard(this.terminal, this.render);
  final Terminal terminal;
  final void Function(String) render;

  static const modeOff = '\x1b[?2004l';
  static const _maxText = 128 * 1024;
  static const _maxCapture = 1024 * 1024;
  static final _echoControls = RegExp(r'\x1b\[(?:[0-9;]*m|[0-2]?K)|[\r\n]');
  static final _redrawControls = RegExp(r'\x1b\[(?:[0-9;]*m|[0-9]*[ABCDK])|[\r\n\b]');
  static final _unexpectedControl = RegExp(r'[\x00-\x1f\x7f-\x9f]');
  _PendingPaste? _pending;
  Timer? _timer;

  static String _flatten(String text) => text.replaceAll('\n', '');

  static String? _visible(String raw, RegExp controls) {
    final text = raw.replaceAll(controls, '');
    return _unexpectedControl.hasMatch(text) ? null : text;
  }

  void begin(String text) {
    cancel();
    if (!terminal.bracketedPasteMode || terminal.isUsingAltBuffer ||
        terminal.insertMode || terminal.originMode || !terminal.autoWrapMode ||
        terminal.cursor.isInverse || text.length > _maxText ||
        !text.contains('\n') ||
        text.codeUnits.any((c) => c != 10 && (c < 32 || c > 126))) return;
    final b = terminal.buffer;
    if (b.marginTop != 0 || b.marginBottom != terminal.viewHeight - 1) return;
    final x = b.cursorX, y = b.absoluteCursorY;
    final line = b.currentLine;
    if (x >= terminal.viewWidth - 1 || line.isWrapped ||
        line.getText(x).trim().isNotEmpty) return;
    // Never truncate existing text below the cursor.
    for (var i = y + 1; i < b.lines.length; i++) {
      if (b.lines[i].getText().isNotEmpty) return;
    }
    final promptCells = <CellData>[];
    for (var i = 0; i < x; i++) {
      final cell = CellData.empty();
      line.getCellData(i, cell);
      promptCells.add(cell);
    }
    _pending = _PendingPaste(
      text: text,
      prefix: line.getText(0, x),
      buffer: b,
      anchor: b.createAnchor(x, y),
      blankBelow: b.lines.length - y - 1,
      width: terminal.viewWidth,
      height: terminal.viewHeight,
      promptCells: promptCells,
      style: CursorStyle(foreground: terminal.cursor.foreground,
          background: terminal.cursor.background, attrs: terminal.cursor.attrs),
    );
  }

  bool _valid(_PendingPaste p) =>
      identical(terminal.buffer, p.buffer) && p.anchor.attached &&
      terminal.viewWidth == p.width && terminal.viewHeight == p.height &&
      terminal.bracketedPasteMode && !terminal.isUsingAltBuffer;

  /// Call before Enter is sent. Any other input invalidates the transaction.
  void accept() {
    final p = _pending;
    if (p == null) return;
    if (p.accepting || !_valid(p)) { cancel(); return; }
    final echo = p.echo.toString();
    final plain = _visible(echo, _echoControls);
    final input = _flatten(p.text);
    // Require Readline active-region escape sequences and the full echo.
    if (!echo.contains('\x1b[7m') || !echo.contains('\x1b[27m') ||
        plain == null ||
        (plain != input && plain != p.prefix + input)) {
      cancel();
      return;
    }
    p.accepting = true;
  }

  void write(String data) {
    final p = _pending;
    if (p == null) { render(data); return; }
    if (!_valid(p)) { cancel(); render(data); return; }
    if (!p.accepting) {
      if (p.echo.length + data.length > _maxCapture) {
        cancel();
      } else {
        p.echo.write(data);
      }
      render(data);
      return;
    }
    // Hold only a potential acceptance prefix until the mode-off delimiter.
    if (p.redraw.length + data.length > _maxCapture) {
      cancel(); render(data); return;
    }
    p.redraw.write(data);
    final received = p.redraw.toString();
    final marker = received.indexOf(modeOff);
    if (marker == -1) {
      _timer ??= Timer(const Duration(milliseconds: 900), cancel);
      return;
    }
    final before = received.substring(0, marker);
    final tail = received.substring(marker);
    final visible = _visible(before, _redrawControls);
    final expected = p.prefix + _flatten(p.text);
    final verified = before.endsWith('\r\n') && visible != null &&
        (visible.isEmpty || expected.endsWith(visible)) &&
        (visible.isEmpty || before.contains('\x1b[') ||
            before.startsWith('\r') || before.startsWith('\b'));
    if (!verified || !_valid(p)) { cancel(); return; }

    _timer?.cancel();
    _timer = null;
    _pending = null;
    // Restore the original prompt cells and replay the verified input
    // with its logical line breaks. The command result is never synthesized.
    final b = p.buffer;
    final at = p.anchor.offset;
    p.anchor.dispose();
    final line = b.lines[at.y];
    while (b.lines.length > at.y + 1) { b.lines.pop(); }
    final originalLength = math.max(p.height, at.y + 1 + p.blankBelow);
    while (b.lines.length < originalLength) {
      b.lines.push(BufferLine(p.width));
    }
    line.eraseRange(at.x, line.length, p.style);
    for (var i = 0; i < p.promptCells.length; i++) {
      line.setCellData(i, p.promptCells[i]);
    }
    line.isWrapped = false;
    b.setCursor(at.x, at.y - b.scrollBack);
    terminal.cursor.foreground = p.style.foreground;
    terminal.cursor.background = p.style.background;
    terminal.cursor.attrs = p.style.attrs;
    render(p.text.replaceAll('\n', '\r\n') + '\r\n' + tail);
  }

  /// All failure/cancellation paths flush buffered raw bytes exactly once.
  void cancel() {
    _timer?.cancel();
    _timer = null;
    final p = _pending;
    _pending = null;
    if (p == null) return;
    p.anchor.dispose();
    if (p.redraw.isNotEmpty) render(p.redraw.toString());
  }
}

class _PendingPaste {
  _PendingPaste({required this.text, required this.prefix, required this.buffer,
    required this.anchor, required this.blankBelow, required this.width,
    required this.height, required this.promptCells, required this.style});
  final String text, prefix;
  final Buffer buffer;
  final CellAnchor anchor;
  final int blankBelow, width, height;
  final List<CellData> promptCells;
  final CursorStyle style;
  final echo = StringBuffer(), redraw = StringBuffer();
  bool accepting = false;
}
