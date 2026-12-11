import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
  static const MethodChannel _updateChannel = MethodChannel('shaire/app_update');

  static const List<String> _knownAbiTokens = [
    'arm64-v8a',
    'armeabi-v7a',
    'armeabi',
    'x86_64',
    'x86',
  ];

  static Uri get latestReleaseUri => Uri.parse(
        'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest',
      );

  /// Queries Android's `Build.SUPPORTED_ABIS` ordered by preference.
  static Future<List<String>> getDeviceSupportedAbis() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const [];
    }
    try {
      final res =
          await _updateChannel.invokeListMethod<String>('getSupportedAbis');
      if (res == null) return const [];
      return res
          .map((e) => e.trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Removes Flutter's `--split-per-abi` versionCode offset (1000 / 2000 / 4000)
  /// when comparing against un-offset tag build numbers (e.g. `v1.0.1+7`).
  static int normalizeSplitBuildNumber(int build, {int? remoteBuild}) {
    if (remoteBuild != null && remoteBuild < 1000 && build >= 1000 && build < 10000) {
      final prefix = build ~/ 1000;
      if (prefix == 1 || prefix == 2 || prefix == 4) {
        return build % 1000;
      }
    }
    return build;
  }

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

    final rawBuild = int.tryParse(currentBuild ?? '') ?? currentBase.build;
    final normalizedBuild = rawBuild == null
        ? null
        : normalizeSplitBuildNumber(rawBuild, remoteBuild: remote.build);

    final current = ParsedVersion(
      currentBase.major,
      currentBase.minor,
      currentBase.patch,
      normalizedBuild,
    );
    return remote.compareTo(current) > 0;
  }

  static bool _isUniversalOrGenericApk(String lowerName) {
    if (lowerName.contains('universal')) return true;
    for (final token in _knownAbiTokens) {
      if (lowerName.contains(token)) return false;
    }
    return true;
  }

  /// Selects the best matching APK asset for [supportedAbis] (ordered by
  /// preference), falling back to a universal/generic APK if available.
  static Map<String, dynamic>? selectBestApkAsset(
    List<dynamic> assets, {
    List<String> supportedAbis = const [],
  }) {
    final apks = <Map<String, dynamic>>[];
    for (final raw in assets) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final name = (map['name'] ?? '').toString().toLowerCase();
      final url = (map['browser_download_url'] ?? '').toString();
      if (name.endsWith('.apk') && url.isNotEmpty) {
        apks.add(map);
      }
    }
    if (apks.isEmpty) return null;

    final releaseApks = apks
        .where((a) => (a['name'] ?? '').toString().toLowerCase().contains('release'))
        .toList();
    final candidates = releaseApks.isNotEmpty ? releaseApks : apks;

    if (supportedAbis.isNotEmpty) {
      for (final rawAbi in supportedAbis) {
        final abi = rawAbi.trim().toLowerCase();
        if (abi.isEmpty) continue;
        for (final asset in candidates) {
          final lower = (asset['name'] ?? '').toString().toLowerCase();
          if (lower.contains(abi)) {
            return asset;
          }
        }
      }
      // Fall back to universal/non-ABI-tagged APK if one exists alongside
      // or instead of split APKs.
      for (final asset in candidates) {
        final lower = (asset['name'] ?? '').toString().toLowerCase();
        if (_isUniversalOrGenericApk(lower)) {
          return asset;
        }
      }
      return null;
    }

    for (final asset in candidates) {
      final lower = (asset['name'] ?? '').toString().toLowerCase();
      if (_isUniversalOrGenericApk(lower)) {
        return asset;
      }
    }
    return candidates.first;
  }

  /// Parses a GitHub Releases API JSON payload into [AppUpdateInfo] if it
  /// contains a compatible `.apk` asset and is newer than
  /// [currentVersion]/[currentBuild].
  static AppUpdateInfo? parseReleaseIfNewer(
    Map<String, dynamic> json, {
    required String currentVersion,
    String? currentBuild,
    List<String> supportedAbis = const [],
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

    final apkAsset = selectBestApkAsset(assets, supportedAbis: supportedAbis);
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

      final abis = await getDeviceSupportedAbis();
      final info = parseReleaseIfNewer(
        decoded,
        currentVersion: pkg.version,
        currentBuild: pkg.buildNumber,
        supportedAbis: abis,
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
