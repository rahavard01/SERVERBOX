import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/tmux_stream.dart';

void main() {
  test(
    'raw pane output survives split octal, ANSI and UTF-8 boundaries',
    () async {
      final wire = utf8.encode(
        '%begin 1 1 0\n%end 1 1 0\n%output %0 \\033[36mسلام █\\134\\015\\012\n'
        '%window-renamed @0 test\n%output %0 \\342\n%output %0 \\226\\210\\033[0m\n',
      );
      final stream = Stream.fromIterable(
        wire.map((b) => Uint8List.fromList([b])),
      );
      expect(
        await tmuxOutput(stream, resumed: false).join(),
        '\x1b[36mسلام █\\\r\n█\x1b[0m',
      );
    },
  );

  test('resume redraws one viewport then continues with new bytes', () async {
    final stream = Stream.value(
      utf8.encode(
        '%output %0 already-in-view\n%begin 1 2 0\nSB-VIEW 3 4 2 0 1 0\n%end 1 2 0\n'
        '%begin 1 3 0\n%output %0 literal\n\nabc>\n%end 1 3 0\n%output %0 tail\n',
      ),
    );
    expect(
      await tmuxOutput(stream, resumed: true).join(),
      '\x1b[1;1H\x1b[2K%output %0 literal\x1b[2;1H\x1b[2K\x1b[3;1H\x1b[2Kabc>'
      '\x1b[0m\x1b[3;5H\x1b[?25h\x1b[?1ltail',
    );
  });

  test('paste and control keys are transmitted as literal bytes only', () {
    final bytes = utf8.encode('سلام\n; echo 1\r\x03\x1b[200~' * 120);
    final result = <int>[];
    for (final command in tmuxInput(bytes)) {
      final line = ascii.decode(command);
      expect(line, matches(RegExp(r'^send-keys -H( [0-9a-f]{2}){1,512}\n$')));
      result.addAll(
        line.trim().split(' ').skip(2).map((v) => int.parse(v, radix: 16)),
      );
    }
    expect(result, bytes);
    expect(ascii.decode(tmuxResize(130, 55)), 'refresh-client -C 130,55\n');
  });
}
