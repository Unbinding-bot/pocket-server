// Stand-in for the Minecraft server JVM used by supervisor tests.
//
// Mirrors the two behaviors the supervisor contract relies on: console output
// on stdout (echo of every stdin line) and a clean exit (code 0) when the
// `stop` command arrives on stdin. Any other input keeps it running.
//
// Usage: dart fake_server_process.dart
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  stdout.writeln('fake-server: ready');

  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    stdout.writeln('echo: $line');
    if (line == 'stop') {
      stdout.writeln('fake-server: stopping');
      exit(0);
    }
  }
  // EOF on stdin: also a clean exit (a dead parent pipe shouldn't hang us).
  exit(0);
}
