import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

/// Do not send both bytes of a Windows clipboard newline to a Unix PTY.
/// ICRNL converts CR to LF, which would insert two logical newlines.
String normalizeTerminalPaste(String text) => text.replaceAll('\r\n', '\n');

/// Native xterm keyboard/IME input already follows the live viewport.
/// Explicit clipboard and toolbar actions use this helper instead.
void scrollTerminalToLive(ScrollController scroll) {
  if (!scroll.hasClients) return;
  final position = scroll.position;
  if (position.hasContentDimensions && position.pixels != position.maxScrollExtent) {
    position.jumpTo(position.maxScrollExtent);
  }
}

/// Owns the range during a custom drag. Native xterm gestures can still
/// select words or clear selection when no drag is active.
class AnchoredSelectionController extends TerminalController {
  bool dragLocked = false;
  VoidCallback? nativeSelection;

  @override
  void setSelection(CellAnchor base, CellAnchor extent, {SelectionMode? mode}) {
    if (dragLocked) {
      base.dispose();
      extent.dispose();
      return;
    }
    super.setSelection(base, extent, mode: mode);
    nativeSelection?.call();
  }

  @override
  void clearSelection() {
    if (!dragLocked) super.clearSelection();
  }

  void setRange(Buffer buffer, CellOffset start, CellOffset end) {
    final current = selection;
    if (current != null && selectionMode == SelectionMode.line &&
        current.begin == start && current.end == end) return;
    super.setSelection(buffer.createAnchorFromOffset(start),
        buffer.createAnchorFromOffset(end), mode: SelectionMode.line);
  }
}

/// Observe only keys that xterm actually encodes, not incoming SSH data or
/// copy shortcuts. Used by desktop callers supplying a plain Terminal.
class ObservedKeyInput implements TerminalInputHandler {
  ObservedKeyInput(this.delegate, this.onInput);
  final TerminalInputHandler? delegate;
  final VoidCallback onInput;

  @override
  String? call(TerminalKeyboardEvent event) {
    final result = delegate?.call(event);
    if (result != null && result.isNotEmpty) onInput();
    return result;
  }
}

bool terminalViewportReady(TerminalViewState? view, Terminal terminal) {
  if (view == null || terminal.buffer.lines.length == 0) return false;
  final render = view.renderTerminal;
  return render.attached && render.hasSize && render.size.width > 0 &&
      render.size.height > 0 && render.cellSize.width > 0 &&
      render.lineHeight > 0;
}

Offset boundedTerminalPoint(TerminalViewState view, Offset global) {
  final render = view.renderTerminal;
  final local = render.globalToLocal(global);
  return Offset(local.dx.clamp(0.0, render.size.width).toDouble(),
      local.dy.clamp(0.0, (render.size.height - .01)
          .clamp(0.0, render.size.height)).toDouble());
}

/// Endpoints are cell boundaries. Keep wide characters intact and avoid
/// reading beyond a line that has been shortened by terminal reflow.
CellOffset terminalSelectionBoundary(TerminalViewState view,
    Terminal terminal, Offset global) {
  final render = view.renderTerminal;
  final bounded = boundedTerminalPoint(view, global);
  final cell = render.getCellOffset(bounded);
  final line = terminal.buffer.lines[cell.y];
  var x = cell.x.clamp(0, line.length);
  if (x >= line.length) return CellOffset(x.clamp(0, terminal.viewWidth), cell.y);
  final origin = render.getOffset(CellOffset(x, cell.y));
  if (x > 0 && line.getWidth(x - 1) == 2) {
    final previous = render.getOffset(CellOffset(x - 1, cell.y));
    x = bounded.dx < previous.dx + render.cellSize.width ? x - 1 : x + 1;
  } else {
    final width = line.getWidth(x) == 2 ? 2 : 1;
    if (bounded.dx >= origin.dx + render.cellSize.width * width / 2) x += width;
  }
  return CellOffset(x.clamp(0, terminal.viewWidth), cell.y);
}

/// A stationary pointer in the inner edge zone starts scrolling after a
/// short dwell. Outside the viewport, scrolling starts on the next tick.
/// All other visible rows can be selected without moving the viewport.
double terminalSelectionEdge(TerminalViewState view, Offset point) {
  final render = view.renderTerminal;
  final y = render.globalToLocal(point).dy;
  final zone = (render.lineHeight / 2).clamp(1.0, 12.0);
  if (y < zone) return (-(1 + (-y / 24).clamp(0.0, 4.0)) * render.lineHeight).toDouble();
  if (y >= render.size.height - zone) {
    return ((1 + ((y - render.size.height) / 24).clamp(0.0, 4.0)) * render.lineHeight).toDouble();
  }
  return 0;
}

/// Anchors are in scrollback, never screen coordinates. The same lifecycle
/// applies to desktop mouse, Android mouse and Android long-press drag.
class TerminalSelectionDrag {
  TerminalSelectionDrag({required this.controller, required this.scroll,
    required this.view, required this.terminal, required this.isMounted}) {
    scroll.addListener(_scrollMoved);
  }
  final AnchoredSelectionController controller;
  final ScrollController scroll;
  final TerminalViewState? Function() view;
  final Terminal Function() terminal;
  final bool Function() isMounted;
  int? pointer;
  CellAnchor? _first, _last;
  Buffer? _buffer;
  Offset? _down, _point;
  bool _dragging = false;
  bool _word = false, _mouse = false;
  Duration? _lastClickTime;
  Offset? _lastClickPoint;
  int? _scheduledScrollGeneration;
  Timer? _timer;
  int _generation = 0, _edgeTicks = 0;
  double _direction = 0;

  bool get active => pointer != null;
  bool get dragging => _dragging;

  bool _ready() => isMounted() && terminalViewportReady(view(), terminal());
  bool _valid() => _ready() && _buffer == terminal().buffer &&
      _first?.attached == true && (!_word || _last?.attached == true);

  void mouseDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        (event.buttons & kPrimaryMouseButton) == 0) return;
    // A fresh primary down supersedes any orphaned pointer, even when the
    // OS did not deliver its up/cancel (focus change, window capture, etc.).
    cancel(preserveClick: true);
    if (!_ready()) return;
    if (controller.selection != null) controller.clearSelection();
    _mouse = true;
    pointer = event.pointer;
    _buffer = terminal().buffer;
    _down = _point = event.position;
    _first = _buffer!.createAnchorFromOffset(
        terminalSelectionBoundary(view()!, terminal(), event.position));
    // Own the gesture from DOWN through the final UP, not just after the
    // movement threshold. Native xterm must not clear/replace our anchors.
    controller.dragLocked = true;
  }

  void wordDown(int id, Offset point, BufferRange range) {
    cancel();
    if (!_ready() || range.isCollapsed) return;
    final normalized = range.normalized;
    pointer = id;
    _buffer = terminal().buffer;
    _first = _buffer!.createAnchorFromOffset(normalized.begin);
    _last = _buffer!.createAnchorFromOffset(normalized.end);
    _down = _point = point;
    _word = _dragging = true;
    controller.dragLocked = true;
  }

  void move(PointerMoveEvent event) {
    if (event.pointer != pointer) return;
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryMouseButton) == 0) {
      cancel();
      return;
    }
    if (!_valid()) { cancel(); return; }
    _point = event.position;
    if (!_dragging && (event.position - _down!).distance < 4) return;
    _dragging = true;
    _lastClickTime = null; _lastClickPoint = null;
    controller.dragLocked = true;
    _extend();
    _updateTimer();
  }

  // A wheel or trackpad can scroll while the pointer itself is stationary.
  // Recompute the moving endpoint from the current viewport, retaining the
  // original BufferLine anchor. Coalesce scroll-driven updates after layout.
  void _scrollMoved() {
    if (!active || !_valid() || _point == null || (!_dragging && !_mouse)) return;
    _dragging = true;
    _lastClickTime = null; _lastClickPoint = null;
    controller.dragLocked = true;
    final generation = _generation;
    if (_scheduledScrollGeneration == generation) return;
    _scheduledScrollGeneration = generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scheduledScrollGeneration == generation) _scheduledScrollGeneration = null;
      if (!active || generation != _generation || !_valid()) return;
      _extend();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _extend() {
    if (!_valid() || _point == null) return;
    final from = _first!.offset;
    final to = terminalSelectionBoundary(view()!, terminal(), _point!);
    if (_word) {
      final last = _last!.offset;
      final cell = view()!.renderTerminal.getCellOffset(
          boundedTerminalPoint(view()!, _point!));
      final word = _buffer!.getWordBoundary(cell);
      final begin = word?.begin ?? to;
      final end = word?.end ?? to;
      final start = begin.isBefore(from) ? begin : from;
      final finish = end.isAfter(last) ? end : last;
      controller.setRange(_buffer!, start, finish);
    } else {
      final forward = !to.isBefore(from);
      controller.setRange(_buffer!, forward ? from : to, forward ? to : from);
    }
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
    _edgeTicks = 0;
    _direction = 0;
  }

  void _updateTimer() {
    if (!_dragging || !_valid() || _point == null) { _stopTimer(); return; }
    final delta = terminalSelectionEdge(view()!, _point!);
    if (delta == 0) { _stopTimer(); return; }
    if (_direction != delta.sign) {
      _stopTimer();
      _direction = delta.sign;
    }
    _timer ??= Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (!_dragging || !_valid() || _point == null) { cancel(); return; }
      if (!scroll.hasClients || !scroll.position.hasContentDimensions) return;
      final currentView = view()!;
      final render = currentView.renderTerminal;
      final y = render.globalToLocal(_point!).dy;
      final delta = terminalSelectionEdge(currentView, _point!);
      if (delta == 0) { _stopTimer(); return; }
      _edgeTicks++;
      final outside = y < 0 || y >= render.size.height;
      if (!outside && _edgeTicks < 7) return;
      final position = scroll.position;
      final next = (position.pixels + delta)
          .clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
      if (next != position.pixels) position.jumpTo(next);
      _extend();
      // Keep following until release: scrollback can grow during the drag.
    });
  }

  void end(PointerEvent event, {VoidCallback? onComplete}) {
    if (event.pointer != pointer) return;
    if (event is PointerCancelEvent) { cancel(); return; }
    pointer = null;
    _stopTimer();
    _point = event.position;
    if (_dragging) {
      _extend();
    } else if (_mouse && _valid()) {
      // Native double-click selection is suppressed during a mouse gesture.
      // Preserve word selection using our own pointer/scroll coordinates.
      final time = _lastClickTime, point = _lastClickPoint;
      if (time != null && point != null &&
          event.timeStamp - time <= kDoubleTapTimeout &&
          (event.position - point).distance <= kDoubleTapSlop) {
        final cell = view()!.renderTerminal.getCellOffset(
            boundedTerminalPoint(view()!, event.position));
        final word = _buffer!.getWordBoundary(cell);
        if (word != null) controller.setRange(_buffer!, word.begin, word.end);
        _lastClickTime = null; _lastClickPoint = null;
      } else {
        _lastClickTime = event.timeStamp; _lastClickPoint = event.position;
      }
    }
    final generation = _generation;
    // Native gestures may finish during this same event. Keep the range
    // locked until then, but never let a stale callback cancel a new drag.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isMounted() || generation != _generation) return;
      cancel(preserveClick: true);
      onComplete?.call();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void cancel({bool preserveClick = false}) {
    _generation++;
    _scheduledScrollGeneration = null;
    if (!preserveClick) { _lastClickTime = null; _lastClickPoint = null; }
    _stopTimer();
    controller.dragLocked = false;
    _first?.dispose();
    _last?.dispose();
    _first = _last = null;
    _buffer = null;
    pointer = null;
    _down = _point = null;
    _dragging = _word = _mouse = false;
  }

  void dispose() {
    cancel();
    scroll.removeListener(_scrollMoved);
  }
}

/// Work around xterm 4.0.0 buffer operations that lose BufferLine ownership.
/// CellAnchor.y comes from the line's index, not its position on screen.
class SelectionSafeTerminal extends Terminal {
  SelectionSafeTerminal({super.maxLines});
  final _resets = <VoidCallback>{};
  void addResetListener(VoidCallback listener) => _resets.add(listener);
  void removeResetListener(VoidCallback listener) => _resets.remove(listener);

  void _invalidate() {
    _pendingTopLine = false;
    for (final listener in _resets.toList()) {
      listener();
    }
  }

  @override
  void eraseScrollbackOnly() {
    _invalidate();
    // trimStart advances the ring head but leaves the surviving line indices
    // unchanged. Re-adopt only the viewport, including rows previously
    // detached by a scroll command earlier in this same packet.
    final first = buffer.scrollBack;
    if (first <= 0) return;
    final visible = List.generate(viewHeight, (i) => lines[first + i]);
    lines.clear();
    lines.pushAll(visible);
  }

  bool get _fullMainScreen =>
      !isUsingAltBuffer &&
      buffer.marginTop == 0 &&
      buffer.marginBottom == viewHeight - 1;

  bool get _atHome => buffer.cursorX == 0 && buffer.cursorY == 0;

  // screen can send Home + ED without a separate ED3 for clear.
  void _beforeFullErase() {
    if (_fullMainScreen && _atHome) {
      eraseScrollbackOnly();
    } else {
      _invalidate();
    }
  }

  @override
  void eraseDisplay() {
    _beforeFullErase();
    super.eraseDisplay();
  }

  // tmux can erase rows 2..end first, then return home and erase row 1.
  // Keep the candidate across SSH packets, never across new text or a reset.
  bool _pendingTopLine = false;

  @override
  void eraseDisplayBelow() {
    _pendingTopLine = _fullMainScreen && buffer.cursorX == 0 && buffer.cursorY == 1;
    if (_atHome) _beforeFullErase();
    super.eraseDisplayBelow();
  }

  @override
  void eraseLineRight() {
    if (_pendingTopLine && _atHome) _beforeFullErase();
    _pendingTopLine = false;
    super.eraseLineRight();
  }

  @override
  void writeChar(int char) {
    _pendingTopLine = false;
    super.writeChar(char);
  }

  @override
  void lineFeed() {
    _pendingTopLine = false;
    super.lineFeed();
  }

  @override
  void useAltBuffer() {
    _invalidate();
    super.useAltBuffer();
  }

  @override
  void useMainBuffer() {
    _invalidate();
    super.useMainBuffer();
  }

  void _repairRows(Buffer target) {
    final rows = target.lines;
    for (var y = target.scrollBack.clamp(0, rows.length); y < rows.length; y++) {
      final line = rows[y];
      if (!line.attached || line.index != y) rows[y] = line;
    }
  }

  @override
  void scrollUp(int amount) {
    _pendingTopLine = false;
    if (_fullMainScreen) {
      final y = buffer.cursorY;
      buffer.setCursorY(buffer.marginBottom);
      final count = amount.clamp(1, viewHeight);
      for (var i = 0; i < count; i++) {
        buffer.index();
      }
      buffer.setCursorY(y);
    } else {
      super.scrollUp(amount);
    }
    _repairRows(buffer);
  }

  @override
  void scrollDown(int amount) {
    super.scrollDown(amount);
    _repairRows(buffer);
  }

  @override
  void deleteLines(int amount) {
    super.deleteLines(amount);
    _repairRows(buffer);
  }

  @override
  void write(String data) {
    super.write(data);
    // Region scrolling and delete-lines can detach moved rows. Only inspect
    // the viewport, never the whole history on each SSH packet.
    _repairRows(buffer);
  }

  @override
  void resize(int newWidth, int newHeight, [int? pixelWidth, int? pixelHeight]) {
    _pendingTopLine = false;
    // xterm's replaceWith writes at the old ring head then resets it to 0.
    // Normalize the ring before reflow after a history overflow.
    if (newWidth != viewWidth && reflowEnabled) {
      final rows = mainBuffer.lines;
      final ordered = rows.toList();
      rows.clear();
      rows.pushAll(ordered);
    }
    super.resize(newWidth, newHeight, pixelWidth, pixelHeight);
    _repairRows(buffer);
  }
}
