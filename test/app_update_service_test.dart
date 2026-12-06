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
  });
}
