import 'package:equatable/equatable.dart';
import 'package:json_annotation/json_annotation.dart';

part 'tunnel_provider.g.dart';

/// A tunnel provider binary published to the release mirror: where to fetch
/// it and how to verify it after download.
@JsonSerializable()
class TunnelProviderData extends Equatable {
  const TunnelProviderData({required this.url, required this.sha1});

  final String url;

  @JsonKey(name: 'sha1')
  final String sha1;

  factory TunnelProviderData.fromJson(Map<String, dynamic> json) =>
      _$TunnelProviderDataFromJson(json);

  Map<String, dynamic> toJson() => _$TunnelProviderDataToJson(this);

  @override
  List<Object?> get props => [url, sha1];
}
