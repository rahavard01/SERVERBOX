import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/metrics.dart';

void main() {
  test('parses counters and calculates deltas without fake first sample', () {
    final at = DateTime.utc(2026, 1, 1);
    final a = Sample.parse('100 60\n1000 400\n2000 1000\n100 200\n12\n0.2', at);
    final b = Sample.parse('200 110\n1000 300\n2000 1200\n300 600\n14\n0.4', at.add(const Duration(seconds: 2)));
    expect(a.cpuSince(null), isNull);
    expect(b.cpuSince(a), 50);
    expect(b.ram, 70);
    expect(b.disk, 60);
    expect(b.rate(a, false), 100);
    expect(b.rate(a, true), 200);
  });
  test('rejects incomplete metrics', () {
    expect(() => Sample.parse('invalid', DateTime.now()), throwsFormatException);
  });
  test('logical CPU counts support old samples and reject unknown counts without inventing a value', () {
    final at = DateTime.utc(2026, 1, 1);
    const raw = '100 60\n1000 400\n2000 1000\n100 200\n12\n0.2';
    expect(Sample.parse(raw, at).cpuCores, isNull);
    for (final count in [1, 4, 64]) {
      expect(Sample.parse('$raw\n$count', at).cpuCores, count);
    }
    for (final count in ['0', '-1', 'invalid']) {
      expect(Sample.parse('$raw\n$count', at).cpuCores, isNull);
    }
  });

}
