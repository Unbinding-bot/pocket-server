import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('probe: raw ServerSocket truncation with Content-Length', () async {
    final body = List.generate(10000, (i) => i % 256);
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((socket) {
      // Drain request head until we see blank line
      socket.listen((data) {
        final dataStr = String.fromCharCodes(data);
        final idx = dataStr.indexOf('\r\n\r\n');
        if (idx != -1) {
          // Hand-written response: full Content-Length, half the body, then RST
          final head =
              'HTTP/1.1 200 OK\r\n'
              'Content-Type: application/octet-stream\r\n'
              'Content-Length: ${body.length}\r\n'
              '\r\n';
          socket.add(head.codeUnits);
          socket.add(body.sublist(0, body.length ~/ 2));
          socket.flush().then((_) => socket.destroy());
        }
      }, onDone: () => socket.destroy());
    });

    final client = http.Client();
    final response = await client.send(
      http.Request('GET', Uri.parse('http://127.0.0.1:${server.port}/x')),
    );
    var received = 0;
    Object? error;
    try {
      await for (final chunk in response.stream) {
        received += chunk.length;
      }
    } catch (e) {
      error = e;
    }
    print(
      'PROBE received=$received error=$error declared=${response.contentLength}',
    );
    client.close();
    await server.close();
  });
}
