import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/mobile_terminal.dart';

void main() {
  test(
    'batched full-page scroll preserves prompt, logo, cursor and anchors',
    () {
      final t = MobileInputTerminal(maxLines: 50)..resize(80, 8);
      final logo = List.generate(6, (i) => '█ logo $i');
      final rows = ['Welcome', 'root# update', ...logo];
      t.write(rows.join('\r\n'));
      final anchor = t.buffer.createAnchor(1, 2);
      t.write('\x1b[4;11H\x1b[3');
      t.write('S');
      expect(t.buffer.scrollBack, 3);
      expect(t.buffer.cursorY, 3);
      expect(t.buffer.cursorX, 10);
      t.write('\x1b[6;1Hlog1\r\nlog2\r\nlog3\x1b[2S');
      expect(t.lines.toList().take(11).map((row) => row.getText()), [
        ...rows,
        'log1',
        'log2',
        'log3',
      ]);
      expect(anchor.attached, isTrue);
      expect(anchor.y, 2);
      anchor.dispose();
      t.write('\x1b[H\x1b[2Jnew');
      expect(t.buffer.scrollBack, 0);
      expect(t.buffer.getText().trim(), 'new');
    },
  );

  test('region and alternate scroll stay local and history stays bounded', () {
    final t = MobileInputTerminal(maxLines: 30)..resize(80, 8);
    t.write('keep\r\n' * 10);
    final history = t.buffer.scrollBack;
    t.write('\x1b[1;6r\x1b[2S\x1b[r\x1b[?1049h\x1b[3S\x1b[?1049l');
    expect(t.buffer.scrollBack, history);
    t.write('\x1b[999999S');
    expect(t.buffer.scrollBack, history + 8);
    t.write('\x1b[3S' * 20);
    expect(t.lines.length, 30);
    for (var i = 0; i < t.lines.length; i++) {
      expect(t.lines[i].index, i);
    }
  });
}
