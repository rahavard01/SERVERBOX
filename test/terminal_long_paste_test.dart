import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/mobile_terminal.dart';
import 'package:xterm/xterm.dart';

const on = '\x1b[?2004h', off = '\x1b[?2004l';
const start = '\x1b[200~', end = '\x1b[201~';

void fragments(Terminal t, String data, int size) {
  for (var i = 0; i < data.length; i += size) {
    t.write(data.substring(i, (i + size).clamp(0, data.length)));
  }
}

String transcript(Terminal t) => t.buffer.getText();

void main() {
  test('verified redraw repairs a damaged multiline echo without altering command bytes', () {
    final t = MobileInputTerminal(maxLines: 1000);
    t.resize(40, 6);
    final sent = <String>[];
    t.onOutput = sent.add;
    t.write('prior output\r\n' + on + 'sb> ');
    const text = 'first\nsecond\nthird\nfourth\nfifth\nsixth\nseventh\nEND';
    t.paste(text);
    fragments(t, '\x1b[7mfirst\r\nsecond\rthird\r\nfourth\rfifth\r\nsixth\r\nseventh\r\nEND\x1b[27m', 3);
    t.keyInput(TerminalKey.enter);
    fragments(t, '\x1b[A\x1b[A\rfifth\rsixth\r\nseventh\rEND\r\n' + off +
        'REAL OUTPUT\r\n' + on + 'sb> ', 2);
    expect(sent, [start + text + end, '\r']);
    final result = transcript(t);
    expect(result, contains('prior output\nsb> ' + text + '\nREAL OUTPUT\nsb>'));
    expect('REAL OUTPUT'.allMatches(result), hasLength(1));
    expect(t.bracketedPasteMode, isTrue);
    t.cancelPendingPaste();
  });

  test('unrecognized output and edited paste are not rewritten', () {
    for (final edited in [false, true]) {
      final guarded = MobileInputTerminal(), raw = Terminal();
      for (final t in [guarded, raw]) {
        t.resize(60, 10);
        t.write(on + 'sb> ');
        t.paste('alpha\nbeta');
        t.write('\x1b[7malpha\r\nbeta\x1b[27m');
        if (edited) { t.keyInput(TerminalKey.backspace); }
        t.keyInput(TerminalKey.enter);
        fragments(t, '\x1b[A\rnot a matching redraw\r\n' + off +
            '100%\r200%\r\n\x1b[31mRED\x1b[0m\r\n', 1);
      }
      expect(transcript(guarded), transcript(raw));
      guarded.cancelPendingPaste();
    }
  });

  test('normal carriage-return output and alternate screen remain verbatim', () {
    final guarded = MobileInputTerminal(), raw = Terminal();
    for (final t in [guarded, raw]) {
      t.resize(60, 10);
      t.write('0%\r50%\r100%\r\n\x1b[?1049h' + on);
      t.paste('alpha\nbeta');
      t.write('\x1b[7malpha\r\nbeta\x1b[27m');
      t.keyInput(TerminalKey.enter);
      fragments(t, '\x1b[A\ralpha\r\nbeta\r\n' + off + '\x1b[?1049l', 2);
    }
    expect(transcript(guarded), transcript(raw));
    guarded.cancelPendingPaste();
  });

  test('partial redraw is flushed unchanged when timeout occurs', () async {
    final guarded = MobileInputTerminal(), raw = Terminal();
    for (final t in [guarded, raw]) {
      t.write(on + 'sb> ');
      t.paste('alpha\nbeta');
      t.write('\x1b[7malpha\r\nbeta\x1b[27m');
      t.keyInput(TerminalKey.enter);
      t.write('\x1b[A\runexpected');
    }
    await Future<void>.delayed(const Duration(milliseconds: 950));
    expect(transcript(guarded), transcript(raw));
    guarded.cancelPendingPaste();
  });

  final fixture = File('test/.readline-long-paste.json');
  test('real over-height Bash: original terminal fails and verified echo remains complete', () {
    final fixtures = jsonDecode(fixture.readAsStringSync()) as List<dynamic>;
    var damagedBaseline = 0;
    for (final item in fixtures) {
      final f = item as Map<String, dynamic>;
      final width = f['width'] as int, height = f['height'] as int;
      final command = f['script'] as String;
      final expected = 'SB_PROMPT> ' + command + '\nSB_RUN_OK\nSB_PROMPT>';
      final raw = Terminal(maxLines: 2000);
      raw.resize(width, height);
      raw.write(f['initial'] as String);
      raw.paste(command);
      raw.write(f['pasted'] as String);
      raw.keyInput(TerminalKey.enter);
      raw.write(f['accepted'] as String);
      if (!transcript(raw).contains(expected)) damagedBaseline++;
      for (final chunk in [1, 7, 8192]) {
        final t = MobileInputTerminal(maxLines: 2000);
        t.resize(width, height);
        final sent = <String>[];
        t.onOutput = sent.add;
        fragments(t, f['initial'] as String, chunk);
        t.paste(command);
        fragments(t, f['pasted'] as String, chunk);
        t.keyInput(TerminalKey.enter);
        fragments(t, f['accepted'] as String, chunk);
        t.cancelPendingPaste();
        expect(sent, [start + command + end, '\r']);
        final actual = transcript(t);
        expect(actual, contains(expected),
            reason: 'Geometry $width x $height, packet $chunk; raw echo/accept: ' +
                jsonEncode([f['pasted'], f['accepted']]));
        expect('SB_RUN_OK'.allMatches(actual), hasLength(1));
        var inverseCells = 0;
        for (var y = 0; y < t.buffer.lines.length; y++) {
          final line = t.buffer.lines[y];
          for (var x = 0; x < line.length; x++) {
            if ((line.getAttributes(x) & CellAttr.inverse) != 0) inverseCells++;
          }
        }
        expect(inverseCells, 0, reason: 'Readline paste region must not remain highlighted after acceptance');
        for (final row in (f['rows'] as List).cast<String>().where((s) => s.isNotEmpty)) {
          expect(row.allMatches(actual), hasLength(1), reason: 'Row duplicated or lost: $row');
        }
      }
    }
    print('Original renderer corruption reproduced in $damagedBaseline / ' + fixtures.length.toString() + ' cases');
    expect(damagedBaseline, greaterThan(0), reason: 'Must exercise the actual old corruption');
  }, skip: fixture.existsSync() ? false : 'Real Bash PTY fixture is generated in Linux CI');
}
