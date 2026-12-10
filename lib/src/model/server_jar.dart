import 'package:equatable/equatable.dart';
import 'package:json_annotation/json_annotation.dart';

part 'server_jar.g.dart';

/// Download data for a vanilla Minecraft server jar in the catalog.
@JsonSerializable()
class ServerJarData extends Equatable {
  const ServerJarData({
    required this.url,
    required this.sha1,
    required this.size,
  });

  final String url;

  @JsonKey(name: 'sha1')
  final String sha1;

  final int size;

  factory ServerJarData.fromJson(Map<String, dynamic> json) =>
      _$ServerJarDataFromJson(json);
  Map<String, dynamic> toJson() => _$ServerJarDataToJson(this);

  @override
  List<Object?> get props => [url, sha1, size];
}
