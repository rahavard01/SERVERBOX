import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/management.dart';

void main() {
  test('shell arguments remain quoted', () {
    expect(shellQuote("a'b"), "'a'\"'\"'b'");
  });
  test('process and service listings are parsed', () {
    expect(parseManaged(ManagementKind.processes, 'PID USER %CPU %MEM COMMAND\n42 root 1.2 0.3 nginx').single.id, '42');
    expect(parseManaged(ManagementKind.services, 'ssh.service loaded active running OpenSSH').single.status, 'active');
  });
  test('docker rows require a valid container id', () {
    expect(parseManaged(ManagementKind.docker, 'abcdef123456\tweb\tUp\tnginx').single.name, 'web');
    expect(parseManaged(ManagementKind.docker, 'bad;command\tweb\tUp\tnginx'), isEmpty);
  });
}
