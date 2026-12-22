import 'dart:convert';
import 'dart:typed_data';

String tmuxAttach(String tmux, int width, int height, {required bool resumed}) {
  final commands = [
    'exec $tmux -u -C attach-session -d -t terminal',
    'refresh-client -C $width,$height',
    if (resumed) ...[
      "display-message -p 'SB-VIEW #{pane_height} #{cursor_x} #{cursor_y} #{alternate_on} #{cursor_flag} #{keypad_cursor_flag}'",
      'capture-pane -pe',
    ] else
      'wait-for -S serverbox-ready',
  ];
  return commands.join(r' \; ');
}

Uint8List tmuxResize(int width, int height) =>
    ascii.encode('refresh-client -C $width,$height\n');

final _hex = List.generate(256, (i) => i.toRadixString(16).padLeft(2, '0'));

Iterable<Uint8List> tmuxInput(Uint8List bytes) sync* {
  for (var start = 0; start < bytes.length; start += 512) {
    final end = (start + 512).clamp(0, bytes.length);
    final command = StringBuffer('send-keys -H');
    for (var i = start; i < end; i++) {
      command.write(' ${_hex[bytes[i]]}');
    }
    yield ascii.encode('$command\n');
  }
}

final _octal = RegExp(r'\\([0-3][0-7]{2})');
final _view = RegExp(r'^SB-VIEW (\d+) (\d+) (\d+) ([01]) ([01]) ([01])$');
final _pane = RegExp(r'^%output %\d+ ');

Stream<String> tmuxOutput(Stream<Uint8List> source, {required bool resumed}) {
  final lines = latin1.decoder.bind(source).transform(const LineSplitter());
  var live = !resumed;
  RegExpMatch? view;
  var remaining = 0;
  final screen = StringBuffer();
  final data = lines.map<List<int>>((line) {
    if (remaining > 0) {
      final row = int.parse(view![1]!) - remaining + 1;
      screen.write('\x1b[$row;1H\x1b[2K$line');
      if (--remaining == 0) {
        final x = int.parse(view![2]!) + 1;
        final y = int.parse(view![3]!) + 1;
        screen.write('\x1b[0m\x1b[$y;${x}H');
        screen.write(view![5] == '1' ? '\x1b[?25h' : '\x1b[?25l');
        screen.write(view![6] == '1' ? '\x1b[?1h' : '\x1b[?1l');
        live = true;
        return latin1.encode(screen.toString());
      }
    } else if (line.startsWith('%error ')) {
      throw const FormatException('tmux command failed');
    } else if (!live) {
      view ??= _view.firstMatch(line);
      if (view != null && line.startsWith('%begin ')) {
        remaining = int.parse(view![1]!);
        if (view![4] == '1') screen.write('\x1b[?1049h');
      }
    } else {
      final header = _pane.firstMatch(line);
      if (header != null) {
        return latin1.encode(
          line
              .substring(header.end)
              .replaceAllMapped(
                _octal,
                (m) => String.fromCharCode(int.parse(m[1]!, radix: 8)),
              ),
        );
      }
    }
    return const [];
  });
  return const Utf8Decoder(allowMalformed: true).bind(data);
}
