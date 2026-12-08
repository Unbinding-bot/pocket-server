// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'minecraft_version.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

VersionData _$VersionDataFromJson(Map<String, dynamic> json) => VersionData(
  jdkMajor: (json['jdk_major'] as num).toInt(),
  mirror: json['mirror'] as String,
  sha512: json['sha512'] as String,
);

Map<String, dynamic> _$VersionDataToJson(VersionData instance) =>
    <String, dynamic>{
      'jdk_major': instance.jdkMajor,
      'mirror': instance.mirror,
      'sha512': instance.sha512,
    };
