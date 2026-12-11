import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/services/app_update_service.dart';

void main() {
  group('AppUpdateService', () {
    test('compares semver tags with optional v prefix and build numbers', () {
      expect(
        AppUpdateService.isNewerVersion(
          remoteTag: 'v1.0.1',
          currentVersion: '1.0.0',
          currentBuild: '1',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isNewerVersion(
          remoteTag: 'v1.0.0+2',
          currentVersion: '1.0.0',
          currentBuild: '1',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isNewerVersion(
          remoteTag: 'v1.0.0',
          currentVersion: '1.0.0',
          currentBuild: '1',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isNewerVersion(
          remoteTag: 'v0.9.9',
          currentVersion: '1.0.0',
          currentBuild: '1',
        ),
        isFalse,
      );
    });

    test('parseReleaseIfNewer extracts APK asset and release notes', () {
      final json = {
        'tag_name': 'v1.1.0+3',
        'draft': false,
        'prerelease': false,
        'body': '- Fixed debt graph\n- Added settlements',
        'html_url': 'https://github.com/rishitdutta/shaire/releases/tag/v1.1.0',
        'assets': [
          {
            'name': 'checksums.txt',
            'browser_download_url': 'https://example.com/checksums.txt',
            'size': 128,
          },
          {
            'name': 'shaire-v1.1.0-release.apk',
            'browser_download_url': 'https://example.com/shaire-v1.1.0-release.apk',
            'size': 26214400,
          },
        ],
      };

      final info = AppUpdateService.parseReleaseIfNewer(
        json,
        currentVersion: '1.0.0',
        currentBuild: '1',
      );

      expect(info, isNotNull);
      expect(info!.versionName, '1.1.0');
      expect(info.buildNumber, 3);
      expect(info.apkFileName, 'shaire-v1.1.0-release.apk');
      expect(info.formattedSize, '25.0 MB');
      expect(info.releaseNotes, contains('Fixed debt graph'));
    });

    test('parseReleaseIfNewer ignores drafts, prereleases, and missing APKs', () {
      expect(
        AppUpdateService.parseReleaseIfNewer(
          {
            'tag_name': 'v2.0.0',
            'draft': true,
            'assets': [
              {'name': 'app.apk', 'browser_download_url': 'https://x/app.apk'}
            ],
          },
          currentVersion: '1.0.0',
        ),
        isNull,
      );
      expect(
        AppUpdateService.parseReleaseIfNewer(
          {
            'tag_name': 'v2.0.0',
            'draft': false,
            'prerelease': false,
            'assets': [
              {'name': 'source.zip', 'browser_download_url': 'https://x/s.zip'}
            ],
          },
          currentVersion: '1.0.0',
        ),
        isNull,
      );
    });

    test('matches split-per-abi APK by preferred device ABI and normalizes build numbers',
        () {
      final splitRelease = {
        'tag_name': 'v1.0.1+7',
        'draft': false,
        'prerelease': false,
        'body': '- bug fixes',
        'html_url': 'https://github.com/rishitdutta/shaire/releases/tag/v1.0.1%2B7',
        'assets': [
          {
            'name': 'app-armeabi-v7a-release.apk',
            'browser_download_url': 'https://example.com/armeabi-v7a.apk',
            'size': 21000000,
          },
          {
            'name': 'app-arm64-v8a-release.apk',
            'browser_download_url': 'https://example.com/arm64-v8a.apk',
            'size': 23000000,
          },
          {
            'name': 'app-x86_64-release.apk',
            'browser_download_url': 'https://example.com/x86_64.apk',
            'size': 24000000,
          },
        ],
      };

      // Installed arm64 split APK from v1.0.1+6 has versionCode = 2006.
      final arm64Info = AppUpdateService.parseReleaseIfNewer(
        splitRelease,
        currentVersion: '1.0.1',
        currentBuild: '2006',
        supportedAbis: const ['arm64-v8a', 'armeabi-v7a'],
      );
      expect(arm64Info, isNotNull);
      expect(arm64Info!.apkFileName, 'app-arm64-v8a-release.apk');

      // Same build (2006 for +6) is not considered older/newer.
      expect(
        AppUpdateService.isNewerVersion(
          remoteTag: 'v1.0.1+6',
          currentVersion: '1.0.1',
          currentBuild: '2006',
        ),
        isFalse,
      );

      // 32-bit-only device picks armeabi-v7a.
      final arm32Info = AppUpdateService.parseReleaseIfNewer(
        splitRelease,
        currentVersion: '1.0.1',
        currentBuild: '1005',
        supportedAbis: const ['armeabi-v7a'],
      );
      expect(arm32Info?.apkFileName, 'app-armeabi-v7a-release.apk');

      // x86_64 emulator picks x86_64.
      final x64Info = AppUpdateService.parseReleaseIfNewer(
        splitRelease,
        currentVersion: '1.0.0',
        currentBuild: '5',
        supportedAbis: const ['x86_64'],
      );
      expect(x64Info?.apkFileName, 'app-x86_64-release.apk');

      // Unsupported ABI returns null when only incompatible split APKs exist.
      expect(
        AppUpdateService.parseReleaseIfNewer(
          splitRelease,
          currentVersion: '1.0.0',
          supportedAbis: const ['riscv64'],
        ),
        isNull,
      );
    });
  });
}
