import 'dart:async';
import 'dart:io';

/// Minimal loopback HTTP server double for the project mirror. Shared by the
/// pipeline and jar/instance test suites: full-body serving with HTTP Range
/// support, an ignoreRange switch (server ignores Range and answers 200), and
/// a truncation mode that aborts the connection mid-body like a flaky mobile
/// mirror.
class FixtureServer {
  HttpServer? _server;
  final List<HttpRequest> requests = [];
  int requestsSingleResponseStatus = 0;
  bool ignoreRange = false;

  /// When set, Range-carrying requests are refused with `416` plus
  /// `Content-Range: bytes */<value>` — how GitHub release assets answer a
  /// resume request whose offset starts at EOF. Range-less requests still get
  /// the normal 200 body, so a client that discards its partial can recover.
  int? range416Total;

  /// When set, every request (Range or not) gets a 416 — a pathological
  /// mirror used to prove the client fails loudly instead of looping.
  bool four16Everything = false;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  }

  int get port => _server!.port;

  String serve(String path, List<int> body) {
    _server!.listen((req) async {
      requests.add(req);
      final range = req.headers.value('Range');
      if (four16Everything) {
        req.response.statusCode = 416;
        req.response.headers.set('Content-Range', 'bytes */${body.length}');
        requestsSingleResponseStatus = 416;
        await req.response.close();
        return;
      }
      if (range != null && range416Total != null) {
        req.response.statusCode = 416;
        req.response.headers.set('Content-Range', 'bytes */$range416Total');
        requestsSingleResponseStatus = 416;
        await req.response.close();
        return;
      }
      if (ignoreRange) req.response.statusCode = 200;
      var status = 200;
      var payload = body;
      if (range != null && !ignoreRange) {
        final m = RegExp(r'bytes=(\d+)-').firstMatch(range)!;
        final start = int.parse(m.group(1)!);
        payload = body.sublist(start);
        status = 206;
      }
      req.response.statusCode = status;
      requestsSingleResponseStatus = status;
      req.response.headers.contentType = ContentType.binary;
      await req.response.addStream(Stream.value(payload));
      await req.response.close();
    }, cancelOnError: true);
    return 'http://127.0.0.1:$port/$path';
  }

  /// Serve [fraction] of the body, then abort the connection mid-stream.
  ///
  /// The body is delivered through a stream that errors after [fraction] of
  /// the bytes: dart:io aborts the connection mid-body (chunked framing is
  /// cut off), which is exactly what a flaky mobile mirror produces. The
  /// client sees a partial body followed by a connection error.
  ///
  /// This implementation emits chunks and then errors to simulate
  /// a network drop.
  String serveTruncated(
    String path,
    List<int> body, {
    required double fraction,
  }) {
    _server!.listen((req) async {
      requests.add(req);
      final cut = (body.length * fraction).toInt();
      final partial = body.sublist(0, cut);
      req.response.headers.contentType = ContentType.binary;
      // Use chunked encoding (no content-length) so we can send partial data
      // then disconnect.
      req.response.statusCode = 200;
      // Emit the data in chunks then error.
      final controller = StreamController<List<int>>();
      req.response.addStream(controller.stream).catchError((_) {});
      // Emit data in small chunks to allow reception.
      const chunkSize = 128;
      for (var i = 0; i < cut; i += chunkSize) {
        final end = (i + chunkSize).clamp(0, cut);
        controller.add(partial.sublist(i, end));
      }
      // Add a tiny delay to let data be received.
      await Future<void>.delayed(const Duration(milliseconds: 1));
      controller.addError(SocketException('connection dropped'));
      await controller.close();
    }, cancelOnError: true);
    return 'http://127.0.0.1:$port/$path';
  }

  Future<void> close() async {
    await _server?.close(force: true);
  }
}
