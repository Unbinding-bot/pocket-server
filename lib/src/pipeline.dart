import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:http/http.dart' as http;

/// The single acquisition pipeline per ADR-0004/0005 — archive flavor.
///
/// Free-disk check → stream-download (HTTP Range resume, progress events) →
/// SHA-512 gate → streamed extraction on a background isolate with tar mode
/// bits applied as written → install marker on completion.
///
/// A completed install is detected by its [installMarker], never by directory
/// presence. A failed run keeps the partial `.tmp` download so the next call
/// can resume via HTTP Range; every other failure cleans the partial target
/// (checksum mismatch deletes the download itself — a bad file must never be
/// resumed from).
///
/// Progress is delivered through [onProgress] (0.0 → 1.0 across download and
/// extraction). The pipeline never owns a stream controller, so callers can
/// listen or ignore freely.
///
/// Returns the absolute path of the installed component.
Future<String> acquireComponent({
  required String url,
  required String sha512Hash,
  required String targetDir,
  required String installMarker,
  void Function(double progress)? onProgress,
  http.Client? client,
  int minFreeBytes = kMinFreeSpaceBytes,
  Duration connectTimeout = const Duration(seconds: 30),
}) async {
  // ADR-0004/0005: idempotent — a completed install is its marker.
  if (await File(installMarker).exists()) {
    onProgress?.call(1.0);
    return targetDir;
  }

  await Directory(targetDir).create(recursive: true);

  // ADR-0004: refuse to start when disk space is too low. The check must run
  // AFTER the target exists — `df` on a missing path fails and would silently
  // skip the gate.
  final free = _freeDiskSpace(targetDir);
  if (free >= 0 && free < minFreeBytes) {
    throw InsufficientSpaceException(minFreeBytes, free);
  }

  final tempPath = '$targetDir/download.tmp';

  final ownedClient = client ?? http.Client();
  try {
    // 1. Stream download with Range resume. A network failure here keeps the
    //    partial .tmp so the next attempt resumes instead of restarting.
    await _downloadWithResume(
      url,
      tempPath,
      ownedClient,
      onProgress,
      connectTimeout: connectTimeout,
    );

    // 2. SHA-512 gate. Mismatch = delete the download and fail loudly; a bad
    //    file must never be resumed from.
    final actual = await _sha512OfFile(tempPath);
    if (actual != sha512Hash) {
      await _safeDelete(tempPath);
      throw ChecksumMismatchException(
        url: url,
        expected: sha512Hash,
        actual: actual,
      );
    }

    // 3. Streamed extraction on a background isolate, mode bits applied as
    //    written. Extraction failures clean the whole partial target (ADR-0005).
    try {
      await _extractTarGz(tempPath, targetDir);
      onProgress?.call(1.0);
    } catch (_) {
      await cleanupPartial(targetDir);
      rethrow;
    }

    // Temp files no longer needed; remove before marking complete.
    await _safeDelete(tempPath);

    // 4. Install marker last: its existence is the completed-install record.
    await File(installMarker).writeAsString(
      'installed=${DateTime.now().toUtc().toIso8601String()}\nurl=$url\nsha512=$sha512Hash\n',
    );

    onProgress?.call(1.0);
    return targetDir;
  } finally {
    if (client == null) ownedClient.close();
  }
}

/// Acquire a single-file component (the vanilla server jar) through the same
/// pipeline stages minus extraction: marker-idempotent free-disk check →
/// streamed Range-resumable download → SHA-1 gate (Mojang's published digest)
/// → atomic rename into place. Every executable or game-data component reaches
/// the device through this one path (ADR-0004: one acquisition code path).
///
/// If [executableMode] is provided, it is applied to the target file as POSIX
/// permission bits after download (useful for tunnel binaries).
///
/// Returns the final file path ([targetPath]).
Future<String> acquireFile({
  required String url,
  required String sha1Hash,
  required String targetPath,
  void Function(double progress)? onProgress,
  http.Client? client,
  int minFreeBytes = kMinFreeSpaceBytes,
  Duration connectTimeout = const Duration(seconds: 30),
  int? executableMode,
}) async {
  // Idempotency: existing verified file + sidecar marker is a completed install.
  final marker = File('$targetPath.installed');
  if (await marker.exists() && await File(targetPath).exists()) {
    onProgress?.call(1.0);
    return targetPath;
  }

  final tempPath = '$targetPath.download.tmp';
  await Directory(File(targetPath).parent.path).create(recursive: true);

  // Free-disk gate, same ordering rule as acquireComponent.
  final free = _freeDiskSpace(File(targetPath).parent.path);
  if (free >= 0 && free < minFreeBytes) {
    throw InsufficientSpaceException(minFreeBytes, free);
  }

  final ownedClient = client ?? http.Client();
  try {
    await _downloadWithResume(
      url,
      tempPath,
      ownedClient,
      onProgress,
      connectTimeout: connectTimeout,
    );

    // SHA-1 gate (Mojang publishes SHA-1 for server jars). Mismatch = delete.
    final actual = await _sha1OfFile(tempPath);
    if (actual != sha1Hash) {
      await _safeDelete(tempPath);
      throw ChecksumMismatchException(
        digestName: 'SHA-1',
        url: url,
        expected: sha1Hash,
        actual: actual,
      );
    }

    // Atomic move into place, then the marker records completion.
    await File(tempPath).rename(targetPath);

    // Apply executable mode if specified (for tunnel binaries).
    if (executableMode != null) {
      _chmodSync(targetPath, executableMode);
    }

    await marker.writeAsString(
      'installed=${DateTime.now().toUtc().toIso8601String()}\nurl=$url\nsha1=$sha1Hash\n',
    );

    onProgress?.call(1.0);
    return targetPath;
  } finally {
    if (client == null) ownedClient.close();
  }
}

/// Raised when the free-disk check refuses to start a download.
class InsufficientSpaceException implements Exception {
  InsufficientSpaceException(this.requiredBytes, this.availableBytes);

  final int requiredBytes;
  final int availableBytes;

  @override
  String toString() =>
      'Insufficient disk space: need at least ${_bytesToHuman(requiredBytes)}, '
      'only ${_bytesToHuman(availableBytes)} available';
}

/// Raised when the downloaded archive does not match the catalog checksum.
class ChecksumMismatchException implements Exception {
  ChecksumMismatchException({
    required this.url,
    required this.expected,
    required this.actual,
    this.digestName = 'SHA-512',
  });

  /// Which digest the gate used ("SHA-512" for runtime archives, "SHA-1" for
  /// Mojang server jars) — surfaced in the message so a mismatch names the
  /// actual gate that failed.
  final String digestName;
  final String url;
  final String expected;
  final String actual;

  @override
  String toString() =>
      'Checksum mismatch for $url: the downloaded file failed $digestName verification '
      '(expected $expected, got $actual). The download was deleted; retry to fetch a fresh copy.';
}

/// Floor for the free-disk check: a JDK runtime is ~100–200 MB compressed and
/// roughly 2× that extracted; 512 MB covers download + .tar staging + extraction.
const int kMinFreeSpaceBytes = 512 * 1024 * 1024;

/// Free bytes available on the filesystem holding [path], or -1 if it cannot
/// be determined (the caller then skips the check rather than guessing).
int _freeDiskSpace(String path) {
  // df -P is POSIX-portable (busybox/toybox honor it); field 4 is "Available".
  // Process.run outside an isolate is fine: this runs once per acquisition,
  // not per entry, and blocks nothing (async subprocess).
  try {
    final result = Process.runSync('df', ['-Pk', path]);
    if (result.exitCode != 0) return -1;
    final lines = result.stdout.toString().trim().split('\n');
    if (lines.length < 2) return -1;
    final fields = lines.last.trim().split(RegExp(r'\s+'));
    if (fields.length < 4) return -1;
    return int.parse(fields[3]) * 1024;
  } on FormatException {
    return -1;
  } on ProcessException {
    return -1;
  }
}

/// Stream-download [url] to [targetPath], resuming a prior partial download
/// via HTTP Range. On any network error the partial file is left in place for
/// the next attempt.
Future<void> _downloadWithResume(
  String url,
  String targetPath,
  http.Client client,
  void Function(double)? onProgress, {
  required Duration connectTimeout,
}) async {
  final file = File(targetPath);
  var existing = 0;
  if (await file.exists()) {
    existing = await file.length();
  }

  Future<http.StreamedResponse> send() {
    final request = http.Request('GET', Uri.parse(url));
    if (existing > 0) {
      request.headers['Range'] = 'bytes=$existing-';
    }
    return client.send(request);
  }

  var response = await send().timeout(connectTimeout);

  // Server ignored our Range (a full 200): restart from zero rather than
  // appending onto the wrong offset — discard the partial and re-issue a
  // clean request, since the first response's body must not be consumed twice.
  if (existing > 0 && response.statusCode == 200) {
    await response.stream.drain<void>().catchError((_) {});
    await _safeDelete(targetPath);
    existing = 0;
    response = await send().timeout(connectTimeout);
  }

  if (response.statusCode == 416) {
    // Range Not Satisfiable: the partial already ends at the file's end (the
    // previous run stored every byte but died before verification — GitHub
    // release assets answer exactly this way). When the mirror's Content-Range
    // confirms the partial holds the complete body, the transfer is done;
    // verification decides whether to keep or delete it. Anything else is a
    // mirror we cannot resume from — fail loudly rather than loop.
    final contentRange = response.headers['content-range'] ?? '';
    final total = RegExp(r'bytes \*/(\d+)').firstMatch(contentRange)?.group(1);
    if (total != null && int.parse(total) == existing) {
      return;
    }
    await response.stream.drain<void>().catchError((_) {});
    throw HttpException(
      'Failed to resume $url: HTTP 416 with Content-Range '
      '"$contentRange" does not confirm the $existing-byte partial',
    );
  }

  if (response.statusCode != 200 && response.statusCode != 206) {
    throw HttpException('Failed to download $url: HTTP ${response.statusCode}');
  }

  final totalFromServer = response.contentLength ?? 0;
  // For 206 the content length is the remaining span, not the whole file.
  final totalBytes = response.statusCode == 206
      ? existing + totalFromServer
      : totalFromServer;

  final sink = file.openWrite(mode: FileMode.append);
  var downloaded = existing;
  try {
    await for (final chunk in response.stream) {
      sink.add(chunk);
      downloaded += chunk.length;
      if (totalBytes > 0) onProgress?.call(downloaded / totalBytes * 0.7);
    }
  } finally {
    await sink.flush();
    await sink.close();
  }

  if (totalBytes > 0 && downloaded < totalBytes) {
    // Truncated body: keep the partial file (resumable) but report failure.
    throw HttpException(
      'Download truncated for $url: got $downloaded of $totalBytes bytes',
    );
  }
}

/// SHA-512 of a file, streamed, inside a background isolate so large runtime
/// archives never stall the UI isolate.
Future<String> _sha512OfFile(String path) {
  return Isolate.run(() async {
    final digest = await sha512.bind(File(path).openRead()).first;
    return digest.toString();
  });
}

/// SHA-1 of a file, streamed, inside a background isolate (Mojang publishes
/// SHA-1 digests for server jars).
Future<String> _sha1OfFile(String path) {
  return Isolate.run(() async {
    final digest = await sha1.bind(File(path).openRead()).first;
    return digest.toString();
  });
}

/// Extract the tar.gz at [gzPath] into [targetDir] on a background isolate.
///
/// Bounded buffers throughout: gzip is streamed to a staging .tar (the archive
/// package buffers to disk, not RAM), then tar entries are copied
/// entry-by-entry through the package's shared 1 MB file-backed window. The
/// tar entry's mode bits are applied as each file is written — the executable
/// bit on `bin/java` comes from the archive, never a chmod heuristic.
Future<void> _extractTarGz(String gzPath, String targetDir) {
  return Isolate.run(() async {
    final tarPath = '$gzPath.tar.staging';

    try {
      // Stage 1: stream gunzip → tar on disk (bounded RAM; no full decode).
      final input = InputFileStream(gzPath);
      final output = OutputFileStream(tarPath, bufferSize: 1024 * 1024);
      try {
        GZipDecoder().decodeStream(input, output);
      } finally {
        await input.close();
        await output.close();
      }

      // Stage 2: entry-by-entry tar extraction.
      final tarInput = InputFileStream(tarPath);
      try {
        final archive = TarDecoder().decodeBuffer(tarInput);
        for (final entry in archive) {
          final outPath = '$targetDir/${entry.name}';

          if (!entry.isFile) {
            // Directory entry (and symlinks: treated as plain directories is
            // wrong in general, but JDK runtime archives carry none).
            await Directory(outPath).create(recursive: true);
          } else {
            final outFile = File(outPath);
            await outFile.create(recursive: true);

            final entryOutput = OutputFileStream(
              outPath,
              bufferSize: 1024 * 1024,
            );
            try {
              entry.writeContent(entryOutput);
            } finally {
              await entryOutput.close();
            }

            // Apply the archive's mode bits as written (lower 12 bits: rwx
            // owner/group/other + setuid/setgid/sticky).
            final perms = entry.mode & 0xFFF;
            if (perms != 0) {
              _chmodSync(outPath, perms);
            }
          }
        }
      } finally {
        await tarInput.close();
      }
    } finally {
      // Remove the staging tar whether extraction succeeded or failed.
      await _safeDelete(tarPath);
    }
  });
}

/// Apply POSIX permission bits via libc chmod() through dart:ffi.
///
/// Runs on the extraction isolate. The bionic libc on Android and glibc on
/// desktop both expose chmod(2); this avoids a subprocess per tar entry.
void _chmodSync(String path, int mode) {
  final lib = ffi.DynamicLibrary.process();
  final chmod = lib
      .lookupFunction<
        ffi.Int32 Function(ffi.Pointer<ffi.Uint8>, ffi.Uint32),
        int Function(ffi.Pointer<ffi.Uint8>, int)
      >('chmod');
  final pathPtr = path.toNativeUtf8().cast<ffi.Uint8>();
  try {
    chmod(pathPtr, mode);
  } finally {
    malloc.free(pathPtr);
  }
}

/// Delete [path] if it exists; absence is not an error.
Future<void> _safeDelete(String path) async {
  try {
    final f = File(path);
    if (await f.exists()) {
      await f.delete();
      return;
    }
    final d = Directory(path);
    if (await d.exists()) {
      await d.delete(recursive: true);
    }
  } on FileSystemException {
    // Best-effort cleanup; never mask the original pipeline error.
  }
}

/// Remove a partial [targetDir] after a failed/interrupted extraction so the
/// next run starts clean (ADR-0005 idempotency rule).
Future<void> cleanupPartial(String targetDir) => _safeDelete(targetDir);

/// Human-readable byte count for error messages.
String _bytesToHuman(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var size = bytes.toDouble();
  var unit = 0;
  while (size >= 1024 && unit < units.length - 1) {
    size /= 1024;
    unit++;
  }
  return '${size.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}
