// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'server_jar.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ServerJarData _$ServerJarDataFromJson(Map<String, dynamic> json) =>
    ServerJarData(
      url: json['url'] as String,
      sha1: json['sha1'] as String,
      size: (json['size'] as num).toInt(),
    );

Map<String, dynamic> _$ServerJarDataToJson(ServerJarData instance) =>
    <String, dynamic>{
      'url': instance.url,
      'sha1': instance.sha1,
      'size': instance.size,
    };
