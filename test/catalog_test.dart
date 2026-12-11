import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_server/src/catalog.dart';
import 'package:pocket_server/src/model/minecraft_version.dart';

void main() {
  test('catalog finds exact version', () {
    final catalog = MinecraftVersionCatalog({
      MinecraftVersion(1, 20, 5): const VersionData(
        jdkMajor: 21,
        mirror: 'shiraishi-21.0.3.tar.gz',
        sha512:
            'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      ),
      MinecraftVersion(1, 17, 0): const VersionData(
        jdkMajor: 17,
        mirror: 'shiraishi-17.0.12.tar.gz',
        sha512:
            'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      ),
      MinecraftVersion(1, 16, 5): const VersionData(
        jdkMajor: 8,
        mirror: 'shiraishi-8.0.412.tar.gz',
        sha512:
            'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      ),
    });
    expect(catalog.find('1.20.5').jdkMajor, equals(21));
    expect(catalog.find('1.20.5').mirror, contains('shiraishi-21'));
  });

  test('catalog finds closest version when exact not present', () {
    final catalog = MinecraftVersionCatalog({
      MinecraftVersion(1, 20, 5): const VersionData(
        jdkMajor: 21,
        mirror: '',
        sha512: '',
      ),
      MinecraftVersion(1, 17, 0): const VersionData(
        jdkMajor: 17,
        mirror: '',
        sha512: '',
      ),
      MinecraftVersion(1, 16, 5): const VersionData(
        jdkMajor: 8,
        mirror: '',
        sha512: '',
      ),
    });
    expect(catalog.find('1.18').jdkMajor, equals(17));
  });

  test('catalog returns lowest version for unknown versions', () {
    final catalog = MinecraftVersionCatalog({
      MinecraftVersion(1, 20, 5): const VersionData(
        jdkMajor: 21,
        mirror: '',
        sha512: '',
      ),
      MinecraftVersion(1, 17, 0): const VersionData(
        jdkMajor: 17,
        mirror: '',
        sha512: '',
      ),
      MinecraftVersion(1, 16, 5): const VersionData(
        jdkMajor: 8,
        mirror: '',
        sha512: '',
      ),
    });
    expect(catalog.find('0.1').jdkMajor, equals(8));
  });

  group(
    'MinecraftVersion value semantics (regression: Equatable base class)',
    () {
      // Regression for the device failure where `class X implements Equatable`
      // kept Object's identity ==, so value-equal keys looked up nothing and
      // the UI reported "no server jar in catalog" for every version.
      test('parsed and constructed instances are equal with equal hashes', () {
        final a = MinecraftVersion.parse('1.17');
        final b = MinecraftVersion(1, 17, 0);
        expect(a, equals(b));
        expect(a.hashCode, equals(b.hashCode));
        expect(a.toString(), equals('1.17.0'));
      });

      test('different versions are never equal', () {
        expect(
          MinecraftVersion.parse('1.16.5'),
          isNot(equals(MinecraftVersion.parse('1.17'))),
        );
      });
    },
  );

  group('bundled catalog.json (regression: real asset parses end to end)', () {
    final json =
        jsonDecode(File('assets/catalog.json').readAsStringSync())
            as Map<String, dynamic>;
    final catalog = MinecraftVersionCatalog.fromJson(json);

    test('parses all three versions and server jars', () {
      expect(catalog.versions, hasLength(3));
      expect(catalog.serverJars, hasLength(3));
    });

    test('every catalog version resolves its server jar by lookup key', () {
      for (final key in ['1.16.5', '1.17', '1.20.5']) {
        final jar = catalog.findServerJar(key);
        expect(jar, isNotNull, reason: 'findServerJar($key) must resolve');
        expect(jar!.sha1, hasLength(40));
        expect(jar.url, startsWith('https://'));
      }
    });

    test('mirrors point at the release assets with SHA-512 hashes', () {
      for (final entry in catalog.versions.values) {
        expect(
          entry.mirror,
          startsWith(
            'https://github.com/Unbinding-bot/pocket-server/releases/download/jre-mirror/',
          ),
        );
        expect(entry.sha512, hasLength(128));
      }
    });
  });
}
