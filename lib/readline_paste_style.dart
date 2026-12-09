import 'package:xterm/xterm.dart';

/// Readline uses SGR inverse video for the active region of a bracketed
/// paste. These are cell attributes, not TerminalController.selection.
/// Older Readline may leave some of those attributes in scrollback after
/// accepting the command, even if every character is already correct.
///
/// Track only the particular paste in the normal buffer. Remove inverse
/// from matching echoed spans after Enter and at the parsed mode-off
/// boundary. Never change text, other attributes, cursor position,
/// unrelated history or output following the delimiter.
class ReadlinePasteStyle {
  ReadlinePasteStyle(this.terminal);
  final Terminal terminal;
  Buffer? _buffer;
  CellAnchor? _anchor;
  String _expected = '';
  Set<String> _logicalLines = {};
  bool _accepted = false, _sawInverse = false;
  String _tail = '';
  static const _inverseOn = '\x1b[7m';
  static const _modeOff = '\x1b[?2004l';
  static final _space = RegExp(r'\s+');
  static String _compact(String value) => value.replaceAll(_space, '');

  void begin(String text) {
    cancel();
    if (!terminal.bracketedPasteMode || terminal.isUsingAltBuffer ||
        terminal.cursor.isInverse || text.isEmpty || text.length > 128 * 1024 ||
        text.codeUnits.any((c) => c < 32 && c != 9 && c != 10 && c != 13)) return;
    final b = terminal.buffer;
    _buffer = b;
    _anchor = b.createAnchor(b.cursorX, b.absoluteCursorY);
    _expected = _compact(text);
    _logicalLines = text.split('\n').map(_compact).where((s) => s.isNotEmpty).toSet();
  }

  bool get _valid => _anchor?.attached == true &&
      identical(_buffer, terminal.buffer) && !terminal.isUsingAltBuffer;

  void observe(String data) {
    if (!_valid) { cancel(); return; }
    final combined = _tail + data;
    final marker = combined.indexOf(_modeOff);
    final echo = marker < 0 ? combined : combined.substring(0, marker);
    if (echo.contains(_inverseOn)) _sawInverse = true;
    _tail = combined.length <= 8 ? combined : combined.substring(combined.length - 8);
  }

  void accept() {
    if (!_valid) { cancel(); return; }
    _accepted = true;
    if (_sawInverse && _clearMatchingCells()) terminal.notifyListeners();
  }

  // Invoked from the escape parser, before any actual command-result
  // bytes after DECSET 2004's reset can be rendered.
  void modeOff() {
    if (_accepted && _valid && _sawInverse) {
      _clearMatchingCells();
    }
    cancel();
  }

  bool _clearMatchingCells() {
    if (!_valid || _expected.isEmpty) return false;
    final buffer = _buffer!, from = _anchor!.offset;
    var changed = false;
    // Only consider cells created at/after the original paste position.
    // Bound the scan even if a broken remote floods the session.
    var visited = 0;
    for (var y = from.y; y < buffer.lines.length && visited < 512 * 1024; y++) {
      final line = buffer.lines[y];
      var x = y == from.y ? from.x.clamp(0, line.length) : 0;
      visited += line.length;
      while (x < line.length) {
        if ((line.getAttributes(x) & CellAttr.inverse) == 0) { x++; continue; }
        final start = x;
        while (x < line.length && (line.getAttributes(x) & CellAttr.inverse) != 0) {
          x++;
        }
        final text = _compact(line.getText(start, x));
        // Positive provenance: actual inverse-video input echo and
        // matching pasted characters. Do not clear arbitrary inverse
        // colored output simply because it appears near the prompt.
        if (text.isEmpty ||
            !(text.length >= 3 && _expected.contains(text) || _logicalLines.contains(text))) continue;
        for (var column = start; column < x; column++) {
          line.setAttributes(column, line.getAttributes(column) & ~CellAttr.inverse);
        }
        changed = true;
      }
    }
    return changed;
  }

  void cancel() {
    _anchor?.dispose();
    _anchor = null;
    _buffer = null;
    _expected = '';
    _logicalLines = {};
    _accepted = _sawInverse = false;
    _tail = '';
  }
}
