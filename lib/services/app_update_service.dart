import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'logger_service.dart';

class AppUpdateInfo {
  final String versionName;
  final int? buildNumber;
  final String tagName;
  final String apkUrl;
  final String apkFileName;
  final int? apkSizeBytes;
  final String releaseNotes;
  final String htmlUrl;

  const AppUpdateInfo({
    required this.versionName,
    this.buildNumber,
    required this.tagName,
    required this.apkUrl,
    required this.apkFileName,
    this.apkSizeBytes,
    required this.releaseNotes,
    required this.htmlUrl,
  });

  String get formattedSize {
    final bytes = apkSizeBytes;
    if (bytes == null || bytes <= 0) return '';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

class ParsedVersion {
  final int major;
  final int minor;
  final int patch;
  final int? build;

  const ParsedVersion(this.major, this.minor, this.patch, [this.build]);

  static ParsedVersion? tryParse(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1);
    }
    if (cleaned.isEmpty) return null;

    int? build;
    final plusIdx = cleaned.indexOf('+');
    if (plusIdx != -1) {
      build = int.tryParse(cleaned.substring(plusIdx + 1).trim());
      cleaned = cleaned.substring(0, plusIdx);
    }

    // Strip any pre-release suffix like -beta.1
    final dashIdx = cleaned.indexOf('-');
    if (dashIdx != -1) {
      cleaned = cleaned.substring(0, dashIdx);
    }

    final parts = cleaned.split('.');
    if (parts.isEmpty) return null;
    final major = int.tryParse(parts[0]);
    final minor = parts.length > 1 ? int.tryParse(parts[1]) : 0;
    final patch = parts.length > 2 ? int.tryParse(parts[2]) : 0;
    if (major == null || minor == null || patch == null) return null;
    return ParsedVersion(major, minor, patch, build);
  }

  int compareTo(ParsedVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    if (build != null && other.build != null && build != other.build) {
      return build!.compareTo(other.build!);
    }
    return 0;
  }
}

class AppUpdateService {
  static const String githubOwner = 'rishitdutta';
  static const String githubRepo = 'shaire';
  static const String _skippedTagKey = 'skipped_update_tag';
  static const String _lastCheckKey = 'last_update_check_ms';

  static Uri get latestReleaseUri => Uri.parse(
        'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest',
      );

  /// Returns true if [remoteTag] is strictly newer than [currentVersion]
  /// (with optional [currentBuild]).
  static bool isNewerVersion({
    required String remoteTag,
    required String currentVersion,
    String? currentBuild,
  }) {
    final remote = ParsedVersion.tryParse(remoteTag);
    final currentBase = ParsedVersion.tryParse(currentVersion);
    if (remote == null || currentBase == null) return false;

    final current = ParsedVersion(
      currentBase.major,
      currentBase.minor,
      currentBase.patch,
      int.tryParse(currentBuild ?? '') ?? currentBase.build,
    );
    return remote.compareTo(current) > 0;
  }

  /// Parses a GitHub Releases API JSON payload into [AppUpdateInfo] if it
  /// contains a `.apk` asset and is newer than [currentVersion]/[currentBuild].
  static AppUpdateInfo? parseReleaseIfNewer(
    Map<String, dynamic> json, {
    required String currentVersion,
    String? currentBuild,
  }) {
    if (json['draft'] == true || json['prerelease'] == true) {
      return null;
    }
    final tagName = (json['tag_name'] ?? '').toString().trim();
    if (tagName.isEmpty) return null;

    if (!isNewerVersion(
      remoteTag: tagName,
      currentVersion: currentVersion,
      currentBuild: currentBuild,
    )) {
      return null;
    }

    final assets = json['assets'];
    if (assets is! List) return null;

    Map<String, dynamic>? apkAsset;
    for (final raw in assets) {
      if (raw is! Map) continue;
      final name = (raw['name'] ?? '').toString().toLowerCase();
      if (name.endsWith('.apk')) {
        apkAsset = Map<String, dynamic>.from(raw);
        if (name.contains('release')) break;
      }
    }
    if (apkAsset == null) return null;

    final downloadUrl = (apkAsset['browser_download_url'] ?? '').toString();
    if (downloadUrl.isEmpty) return null;

    final parsed = ParsedVersion.tryParse(tagName);
    final cleanVersion = parsed != null
        ? '${parsed.major}.${parsed.minor}.${parsed.patch}'
        : tagName;

    return AppUpdateInfo(
      versionName: cleanVersion,
      buildNumber: parsed?.build,
      tagName: tagName,
      apkUrl: downloadUrl,
      apkFileName: (apkAsset['name'] ?? 'shaire-update.apk').toString(),
      apkSizeBytes: (apkAsset['size'] as num?)?.toInt(),
      releaseNotes: (json['body'] ?? '').toString().trim(),
      htmlUrl: (json['html_url'] ?? '').toString(),
    );
  }

  /// Checks GitHub Releases for a newer APK.
  ///
  /// When [respectCooldownAndSkip] is true (e.g. automatic startup check),
  /// checks at most once every 6 hours and ignores versions the user chose to
  /// skip.
  static Future<AppUpdateInfo?> checkForUpdate({
    bool respectCooldownAndSkip = true,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      if (respectCooldownAndSkip) {
        final lastMs = prefs.getInt(_lastCheckKey) ?? 0;
        final elapsed = DateTime.now().millisecondsSinceEpoch - lastMs;
        if (elapsed < const Duration(hours: 6).inMilliseconds) {
          return null;
        }
      }

      final pkg = await PackageInfo.fromPlatform();
      final response = await http.get(
        latestReleaseUri,
        headers: const {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 10));

      await prefs.setInt(_lastCheckKey, DateTime.now().millisecondsSinceEpoch);

      if (response.statusCode != 200) {
        LoggerService.debug(
            'GitHub release check returned ${response.statusCode}');
        return null;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;

      final info = parseReleaseIfNewer(
        decoded,
        currentVersion: pkg.version,
        currentBuild: pkg.buildNumber,
      );
      if (info == null) return null;

      if (respectCooldownAndSkip) {
        final skipped = prefs.getString(_skippedTagKey);
        if (skipped == info.tagName) {
          return null;
        }
      }

      return info;
    } catch (e) {
      LoggerService.debug('App update check failed: $e');
      return null;
    }
  }

  static Future<void> skipVersion(String tagName) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_skippedTagKey, tagName);
  }

  static Stream<OtaEvent> downloadAndInstall(AppUpdateInfo info) {
    return OtaUpdate().execute(
      info.apkUrl,
      destinationFilename: info.apkFileName,
    );
  }
}
