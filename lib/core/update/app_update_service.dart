import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../app/app_info.dart';
import 'app_update_errors.dart';

/// APP GitHub Release 发布仓库；可通过 `--dart-define=APP_UPDATE_REPO=owner/repo` 覆盖。
const String kAppUpdateRepository = String.fromEnvironment(
  'APP_UPDATE_REPO',
  defaultValue: 'QiYueYiya/car-assistant-app',
);

/// APP 安装包命名前缀：`car-assistant-app-v<version>.apk`。
const String kAppUpdateApkPrefix = 'car-assistant-app-v';

/// Release 校验和文件名（`SHA256SUMS.txt`）。
const String kAppUpdateChecksumAssetName = 'SHA256SUMS.txt';

/// GitHub Release API 响应大小上限（512 KB）。
const int kMaxAppReleaseResponseBytes = 512 * 1024;

/// 更新日志展示上限：最多 80 行 / 4000 字符。
const int kMaxAppChangelogLines = 80;
const int kMaxAppChangelogChars = 4000;
const String kEmptyAppChangelogText = '暂无更新日志';

final RegExp _semverPattern = RegExp(r'^(\d+)\.(\d+)\.(\d+)$');
final RegExp _tagPattern = RegExp(r'^[vV]?(\d+\.\d+\.\d+)$');
final RegExp _repositoryPattern = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$');

class AppUpdateException implements Exception {
  const AppUpdateException(this.code);

  final String code;

  @override
  String toString() => 'AppUpdateException($code)';
}

/// 语义化版本 `major.minor.patch`。
class AppSemanticVersion {
  const AppSemanticVersion(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  static AppSemanticVersion? tryParse(String raw) {
    final RegExpMatch? match = _semverPattern.firstMatch(raw.trim());
    if (match == null) return null;
    final int? major = int.tryParse(match.group(1)!);
    final int? minor = int.tryParse(match.group(2)!);
    final int? patch = int.tryParse(match.group(3)!);
    if (major == null || minor == null || patch == null) return null;
    return AppSemanticVersion(major, minor, patch);
  }

  int compareTo(AppSemanticVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  @override
  String toString() => '$major.$minor.$patch';
}

/// 最新 GitHub Release 解析结果（仅在有新版本时返回）。
class AppReleaseInfo {
  const AppReleaseInfo({
    required this.version,
    required this.tagName,
    required this.changelog,
    required this.releasePageUri,
    required this.apkAssetName,
  });

  final String version;
  final String tagName;
  final String changelog;
  final Uri releasePageUri;
  final String apkAssetName;
}

/// 网络传输抽象，便于测试注入 GitHub API 响应。
abstract class AppUpdateTransport {
  Future<String> getText(Uri uri);
}

/// 基于 `dart:io` HttpClient 的默认实现：仅获取 GitHub Release JSON。
class HttpAppUpdateTransport implements AppUpdateTransport {
  HttpAppUpdateTransport({
    this.timeout = const Duration(seconds: 20),
    this.userAgent = 'car-assistant-app/$kAppVersion',
  });

  final Duration timeout;
  final String userAgent;

  @override
  Future<String> getText(Uri uri) async {
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    try {
      final HttpClientRequest request = await client.getUrl(uri).timeout(timeout);
      request.followRedirects = true;
      request.maxRedirects = 5;
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final HttpClientResponse response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        if (response.statusCode == HttpStatus.notFound) {
          throw const AppUpdateException(AppUpdateErrorCode.releaseNotFound);
        }
        throw AppUpdateException('http_${response.statusCode}');
      }
      final int contentLength = response.contentLength;
      if (contentLength > kMaxAppReleaseResponseBytes) {
        throw const AppUpdateException(AppUpdateErrorCode.responseTooLarge);
      }
      final BytesBuilder builder = BytesBuilder(copy: false);
      int received = 0;
      await for (final List<int> chunk in response.timeout(timeout)) {
        received += chunk.length;
        if (received > kMaxAppReleaseResponseBytes) {
          throw const AppUpdateException(AppUpdateErrorCode.responseTooLarge);
        }
        builder.add(chunk);
      }
      try {
        return utf8.decode(builder.takeBytes());
      } catch (_) {
        throw const AppUpdateException(AppUpdateErrorCode.invalidResponse);
      }
    } on AppUpdateException {
      rethrow;
    } on TimeoutException {
      throw const AppUpdateException(AppUpdateErrorCode.networkTimeout);
    } on SocketException {
      throw const AppUpdateException(AppUpdateErrorCode.networkError);
    } on HttpException {
      throw const AppUpdateException(AppUpdateErrorCode.networkError);
    } catch (_) {
      throw const AppUpdateException(AppUpdateErrorCode.networkError);
    } finally {
      client.close(force: true);
    }
  }
}

/// 查询 GitHub Release 最新正式版，判断是否存在高于当前版本的新版本。
class AppUpdateService {
  AppUpdateService({
    AppUpdateTransport? transport,
    this.repository = kAppUpdateRepository,
    this.apiBase = 'https://api.github.com',
    this.currentVersion = kAppVersion,
  }) : _transport = transport ?? HttpAppUpdateTransport();

  final AppUpdateTransport _transport;
  final String repository;
  final String apiBase;
  final String currentVersion;

  /// 返回新版本信息；无更新返回 null；网络/格式/资产缺失抛出 [AppUpdateException]。
  Future<AppReleaseInfo?> checkForUpdate() async {
    if (!_repositoryPattern.hasMatch(repository)) {
      throw const AppUpdateException(AppUpdateErrorCode.invalidRepository);
    }
    final AppSemanticVersion? current = AppSemanticVersion.tryParse(currentVersion);
    if (current == null) {
      throw const AppUpdateException(AppUpdateErrorCode.invalidVersion);
    }
    final String base = apiBase.replaceAll(RegExp(r'/+$'), '');
    final Uri uri = Uri.parse('$base/repos/$repository/releases/latest');
    final String responseText = await _transport.getText(uri);

    final Map<String, dynamic> release;
    try {
      final Object? decoded = jsonDecode(responseText);
      if (decoded is! Map<String, dynamic>) {
        throw const AppUpdateException(AppUpdateErrorCode.invalidRelease);
      }
      release = decoded;
    } on AppUpdateException {
      rethrow;
    } catch (_) {
      throw const AppUpdateException(AppUpdateErrorCode.invalidRelease);
    }

    final Object? rawTag = release['tag_name'];
    if (rawTag is! String) {
      throw const AppUpdateException(AppUpdateErrorCode.invalidVersion);
    }
    final String tagName = rawTag.trim();
    final RegExpMatch? tagMatch = _tagPattern.firstMatch(tagName);
    if (tagMatch == null) {
      throw const AppUpdateException(AppUpdateErrorCode.invalidVersion);
    }
    final String version = tagMatch.group(1)!;
    final AppSemanticVersion? latest = AppSemanticVersion.tryParse(version);
    if (latest == null) {
      throw const AppUpdateException(AppUpdateErrorCode.invalidVersion);
    }
    if (latest.compareTo(current) <= 0) return null;

    final String apkAssetName = '$kAppUpdateApkPrefix$version.apk';
    bool hasApkAsset = false;
    bool hasChecksumAsset = false;
    final Object? rawAssets = release['assets'];
    if (rawAssets is List) {
      for (final Object? rawAsset in rawAssets) {
        if (rawAsset is! Map) continue;
        final Object? name = rawAsset['name'];
        if (name == apkAssetName) {
          hasApkAsset = true;
        } else if (name == kAppUpdateChecksumAssetName) {
          hasChecksumAsset = true;
        }
      }
    }
    if (!hasApkAsset) {
      throw const AppUpdateException(AppUpdateErrorCode.releaseAssetMissing);
    }
    if (!hasChecksumAsset) {
      throw const AppUpdateException(AppUpdateErrorCode.checksumFileMissing);
    }

    return AppReleaseInfo(
      version: version,
      tagName: tagName,
      changelog: _formatChangelog(release['body']),
      releasePageUri: _releasePageUri(release['html_url'], tagName),
      apkAssetName: apkAssetName,
    );
  }

  Uri _releasePageUri(Object? rawHtmlUrl, String tagName) {
    if (rawHtmlUrl is String && rawHtmlUrl.trim().isNotEmpty) {
      final Uri? parsed = Uri.tryParse(rawHtmlUrl.trim());
      if (parsed != null &&
          parsed.scheme == 'https' &&
          parsed.host == 'github.com' &&
          parsed.path.startsWith('/')) {
        return parsed;
      }
    }
    return Uri.https('github.com', '/$repository/releases/tag/${Uri.encodeComponent(tagName)}');
  }

  String _formatChangelog(Object? raw) {
    if (raw is! String) return kEmptyAppChangelogText;
    final List<String> lines = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .map((String line) => line.trimRight())
        .toList();
    while (lines.isNotEmpty && lines.first.trim().isEmpty) {
      lines.removeAt(0);
    }
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
    if (lines.isEmpty) return kEmptyAppChangelogText;
    String text = lines.take(kMaxAppChangelogLines).join('\n').trim();
    if (text.isEmpty) return kEmptyAppChangelogText;
    if (text.length > kMaxAppChangelogChars) {
      text = '${text.substring(0, kMaxAppChangelogChars)}…';
    }
    return text;
  }
}
