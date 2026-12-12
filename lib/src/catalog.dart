import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pocket_server/src/model/minecraft_version.dart';
import 'package:pocket_server/src/model/server_jar.dart';
import 'package:pocket_server/src/model/tunnel_provider.dart';

/// The version catalog: Minecraft version → required runtime, and
/// Minecraft version → vanilla server jar download.
@immutable
class MinecraftVersionCatalog {
  const MinecraftVersionCatalog(
    this.versions, {
    this.serverJars = const {},
    this.tunnelProviders = const {},
  });

  final Map<MinecraftVersion, VersionData> versions;

  /// Vanilla server jar download per Minecraft version (exact keys only).
  final Map<MinecraftVersion, ServerJarData> serverJars;

  /// Tunnel provider binary downloads, keyed by provider name
  /// ('playit', 'bore').
  final Map<String, TunnelProviderData> tunnelProviders;

  /// Find the version data for a given Minecraft version string.
  /// Throws an [ArgumentError] if the version is completely unsupported.
  VersionData find(String versionStr) {
    final version = MinecraftVersion.parse(versionStr);

    // 1. Exact match
    if (versions.containsKey(version)) {
      return versions[version]!;
    }

    // 2. Find the highest version in the catalog that is <= the requested version.
    final keys = versions.keys.toList()..sort();
    MinecraftVersion? bestMatch;
    for (final key in keys) {
      if (key <= version) {
        bestMatch = key;
      } else {
        break;
      }
    }

    if (bestMatch != null) {
      return versions[bestMatch]!;
    }

    // 3. Fallback to the earliest entry if the requested version is even older than the catalog floor.
    if (versions.isNotEmpty) {
      return versions[keys.first]!;
    }

    throw StateError('Catalog is empty');
  }

  /// Exact-match server jar data for a Minecraft version string, or null.
  ServerJarData? findServerJar(String versionStr) {
    final version = MinecraftVersion.parse(versionStr);
    return serverJars[version];
  }

  /// Load catalog from assets.
  static Future<MinecraftVersionCatalog> loadFromBundle() async {
    final json = await rootBundle.loadString('assets/catalog.json');
    return MinecraftVersionCatalog.fromJson(
      jsonDecode(json) as Map<String, dynamic>,
    );
  }

  /// Factory to load from a JSON map.
  factory MinecraftVersionCatalog.fromJson(Map<String, dynamic> json) {
    final map = json['minecraft_versions'] as Map<String, dynamic>;
    final jars = json['server_jars'] as Map<String, dynamic>?;
    final tunnels = json['tunnel_providers'] as Map<String, dynamic>?;
    return MinecraftVersionCatalog(
      map.map(
        (k, v) => MapEntry(
          MinecraftVersion.parse(k),
          VersionData.fromJson(v as Map<String, dynamic>),
        ),
      ),
      serverJars: jars == null
          ? const {}
          : jars.map(
              (k, v) => MapEntry(
                MinecraftVersion.parse(k),
                ServerJarData.fromJson(v as Map<String, dynamic>),
              ),
            ),
      tunnelProviders: tunnels == null
          ? const {}
          : tunnels.map(
              (k, v) => MapEntry(
                k,
                TunnelProviderData.fromJson(v as Map<String, dynamic>),
              ),
            ),
    );
  }
}
