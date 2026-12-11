import 'dart:io';

/// One Minecraft Java Edition server (GLOSSARY: Server instance): its working
/// directory (world, config, jars), its lifecycle state, and the JVM process
/// that runs it. This class owns the on-disk layout; [ServerSupervisor]
/// (supervisor.dart) owns the running process.
///
/// ADR-0008 storage layout: one app dir for runtimes, one for instances.
class ServerInstance {
  ServerInstance({
    required this.rootDir,
    required this.minecraftVersion,
    required this.jdkMajor,
  });

  /// Name of the app directory holding installed runtime archives' contents
  /// (one subdir per JDK major: `jdk8`, `jdk17`, `jdk21`).
  static const String runtimesDirName = 'routines';

  /// Name of the app directory holding server instances (one subdir per
  /// instance, named after the Minecraft version it serves).
  static const String instancesDirName = 'instances';

  /// Name of the file inside an instance directory that stores its runtime
  /// pin (GLOSSARY: Runtime pin) — the JDK major as one line of text.
  /// Written when the pin changes; read at discovery so a repinned instance
  /// survives app restarts (the catalog's pin is only the initial default).
  static const String runtimePinFileName = 'runtime.pin';

  /// Absolute path of this instance's working directory — where the server
  /// jar lives, where the JVM starts, where the world is written.
  final String rootDir;

  /// The Minecraft version this instance serves (also its directory name).
  final String minecraftVersion;

  /// JDK major the instance is pinned to (GLOSSARY: Runtime pin).
  final int jdkMajor;

  String get serverJarPath => '$rootDir/server.jar';
  String get eulaPath => '$rootDir/eula.txt';

  /// The runtime directory this instance resolves its JVM from.
  static String runtimeDirFor(String appSupportDir, int jdkMajor) =>
      '$appSupportDir/$runtimesDirName/jdk$jdkMajor';

  /// The instance directory for a given Minecraft version.
  static String instanceDirFor(String appSupportDir, String minecraftVersion) =>
      '$appSupportDir/$instancesDirName/$minecraftVersion';

  /// The runtime pin stored per instance, or null when the instance uses the
  /// catalog's default pin (file absent) or holds an unparseable value.
  static Future<int?> readRuntimePin(String instanceRootDir) async {
    final file = File('$instanceRootDir/$runtimePinFileName');
    if (!await file.exists()) return null;
    return int.tryParse((await file.readAsString()).trim());
  }

  /// Store this instance's runtime pin ([jdkMajor]) to disk.
  static Future<void> writeRuntimePin(
    String instanceRootDir,
    int jdkMajor,
  ) async {
    await Directory(instanceRootDir).create(recursive: true);
    await File(
      '$instanceRootDir/$runtimePinFileName',
    ).writeAsString('$jdkMajor\n', flush: true);
  }

  /// Create the instance directory and accept the Minecraft EULA on the
  /// player's behalf BEFORE first start: the vanilla server refuses to boot
  /// (writes eula.txt and exits 1) until it reads `eula=true`. Writing it up
  /// front is what makes the first start go straight to the ready line.
  Future<void> acceptEula() async {
    await Directory(rootDir).create(recursive: true);
    await File(eulaPath).writeAsString(
      '# eula.txt accepted by PocketServer on behalf of the host player\n'
      '# (${DateTime.now().toUtc().toIso8601String()})\n'
      'eula=true\n',
      flush: true,
    );
  }

  /// Whether the EULA acceptance file is already in place.
  Future<bool> eulaAccepted() => File(eulaPath).exists();

  /// Resolve the bionic `java` launcher inside an installed runtime directory.
  ///
  /// The runtime archives carry a `jdkN/` top-level prefix, so the launcher
  /// sits either at `<runtimeDir>/bin/java` or one level deeper at
  /// `<runtimeDir>/jdkN/bin/java`. Returns null when no launcher exists —
  /// the caller surfaces "runtime not installed" rather than guessing.
  static Future<String?> resolveJavaBinary(String runtimeDir) async {
    final direct = File('$runtimeDir/bin/java');
    if (await direct.exists()) return direct.path;

    final dir = Directory(runtimeDir);
    if (!await dir.exists()) return null;
    await for (final child in dir.list(followLinks: false)) {
      if (child is Directory) {
        final candidate = File('${child.path}/bin/java');
        if (await candidate.exists()) return candidate.path;
      }
    }
    return null;
  }

  /// LD_LIBRARY_PATH directories derived from the resolved launcher path.
  /// `<runtime>/[jdkN/]bin/java` → `<runtime>/[jdkN/]lib…` — the same tree the
  /// launcher itself lives in, which is where the JDK ships its .so files.
  /// The loader ignores entries that don't exist, so all generations' layouts
  /// are listed (`lib/server` on JDK 9+, `lib/aarch64/server` on JDK 8).
  /// JDK 8's launcher needs `libjli.so`, shipped under `lib/aarch64/jli/` in
  /// the multiarch JRE (device-verified Tier-2 finding); `lib/arm/jli` is the
  /// 32-bit symmetric entry.
  static List<String> libraryDirsForJava(String javaBinaryPath) {
    final binDir = File(javaBinaryPath).parent.path; // .../jdkN/bin
    final home = binDir.substring(0, binDir.length - '/bin'.length); // .../jdkN
    return [
      '$home/lib',
      '$home/lib/server',
      '$home/lib/aarch64/server',
      '$home/lib/arm/server',
      '$home/lib/aarch64/jli',
      '$home/lib/arm/jli',
    ];
  }

  /// The child-process command line (ADR-0002: the JVM is execve'd, never
  /// dlopen'd — this argv IS the process). `nogui` (no dashes) is the flag
  /// every vanilla generation accepts to keep the AWT console from starting.
  ///
  /// 512M default: leaves headroom on low-end devices (and the 1G emulator,
  /// where the 1024M default crashed the JVM with an assembler "Field too
  /// big for insn" internal error before reaching the ready line).
  List<String> jvmArguments({
    required String javaBinary,
    int maxHeapMb = 512,
  }) => [javaBinary, '-Xmx${maxHeapMb}M', '-jar', 'server.jar', 'nogui'];
}
