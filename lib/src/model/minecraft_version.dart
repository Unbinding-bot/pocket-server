import 'package:equatable/equatable.dart';
import 'package:json_annotation/json_annotation.dart';

part 'minecraft_version.g.dart';

/// Data for a single Minecraft version entry in the catalog.
@JsonSerializable()
class VersionData extends Equatable {
  const VersionData({
    required this.jdkMajor,
    required this.mirror,
    required this.sha512,
  });

  @JsonKey(name: 'jdk_major')
  final int jdkMajor;
  final String mirror;
  final String sha512;

  factory VersionData.fromJson(Map<String, dynamic> json) =>
      _$VersionDataFromJson(json);
  Map<String, dynamic> toJson() => _$VersionDataToJson(this);

  @override
  List<Object?> get props => [jdkMajor, mirror, sha512];
}

/// A parsed Minecraft version (major.minor.patch) for comparison.
class MinecraftVersion extends Equatable
    implements Comparable<MinecraftVersion> {
  const MinecraftVersion(this.major, this.minor, [this.patch = 0]);

  final int major;
  final int minor;
  final int patch;

  factory MinecraftVersion.parse(String version) {
    final parts = version.split('.').map(int.parse).toList();
    if (parts.length == 1) return MinecraftVersion(parts[0], 0, 0);
    if (parts.length == 2) return MinecraftVersion(parts[0], parts[1], 0);
    return MinecraftVersion(parts[0], parts[1], parts[2]);
  }

  @override
  int compareTo(MinecraftVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool operator >=(MinecraftVersion other) => compareTo(other) >= 0;
  bool operator <=(MinecraftVersion other) => compareTo(other) <= 0;
  bool operator >(MinecraftVersion other) => compareTo(other) > 0;
  bool operator <(MinecraftVersion other) => compareTo(other) < 0;

  @override
  String toString() => '$major.$minor.$patch';

  @override
  List<Object?> get props => [major, minor, patch];

  @override
  bool? get stringify => true;
}
