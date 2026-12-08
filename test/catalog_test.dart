import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_server/src/catalog.dart';
import 'package:pocket_server/src/model/minecraft_version.dart';

void main() {
  test('catalog finds exact version', () {
    final catalog = MinecraftVersionCatalog({
      MinecraftVersion(1, 20, 5): const VersionData(jdkMajor: 21, mirror: 'shiraishi-21.0.3.tar.gz', sha512: 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'),
      MinecraftVersion(1, 17, 0): const VersionData(jdkMajor: 17, mirror: 'shiraishi-17.0.12.tar.gz', sha512: 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'),
      MinecraftVersion(1, 16, 5): const VersionData(jdkMajor: 8, mirror: 'shiraishi-8.0.412.tar.gz', sha512: 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'),
    });
    expect(catalog.find('1.20.5').jdkMajor, equals(21));
    expect(catalog.find('1.20.5').mirror, contains('shiraishi-21'));
  });

  test('catalog finds closest version when exact not present', () {
    final catalog = MinecraftVersionCatalog({
      MinecraftVersion(1, 20, 5): const VersionData(jdkMajor: 21, mirror: '', sha512: ''),
      MinecraftVersion(1, 17, 0): const VersionData(jdkMajor: 17, mirror: '', sha512: ''),
      MinecraftVersion(1, 16, 5): const VersionData(jdkMajor: 8, mirror: '', sha512: ''),
    });
    expect(catalog.find('1.18').jdkMajor, equals(17));
  });

  test('catalog returns lowest version for unknown versions', () {
    final catalog = MinecraftVersionCatalog({
      MinecraftVersion(1, 20, 5): const VersionData(jdkMajor: 21, mirror: '', sha512: ''),
      MinecraftVersion(1, 17, 0): const VersionData(jdkMajor: 17, mirror: '', sha512: ''),
      MinecraftVersion(1, 16, 5): const VersionData(jdkMajor: 8, mirror: '', sha512: ''),
    });
    expect(catalog.find('0.1').jdkMajor, equals(8));
  });
}
