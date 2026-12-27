import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;

import '../../app/app_info.dart';
import 'firmware_contract.g.dart';

export 'firmware_contract.g.dart';

// 发布约定常量由发布契约 JSON 生成：lib/core/ota/firmware_contract.g.dart。

/// 本地更新只允许选择 GitHub Release 下载的 zip 压缩包。
const List<String> kLocalFirmwareExtensions = <String>['zip'];

/// 资源上限：防止恶意/异常 zip 或超大下载导致内存耗尽（固件镜像通常 < 2 MB）。
const int kMaxFirmwareZipBytes = 8 * 1024 * 1024;
const int kMaxFirmwareUnpackedBytes = 8 * 1024 * 1024;
const int kMaxFirmwareManifestBytes = 64 * 1024;
const int kMaxManifestRawBytes = 256 * 1024;

/// 判断文件名是否为固件 zip 包。
bool isLocalFirmwareName(String name) => name.toLowerCase().endsWith('.zip');

/// GitHub Release 固件 zip 命名：`<zip_prefix>-v<version>-<board>.zip`。
final RegExp kFirmwareZipNamePattern = RegExp(
  '^$kFirmwareZipPrefix-v?(.+)-(${kFirmwareBoards.join('|')})\\.zip\$',
);

/// 解析 GitHub Release 固件 zip 文件名；不匹配返回 null。
RegExpMatch? matchFirmwareZipName(String name) =>
    kFirmwareZipNamePattern.firstMatch(name.trim().toLowerCase());

/// 默认发布仓库；可通过 `--dart-define=FIRMWARE_RELEASE_REPO=owner/repo` 覆盖。
const String kFirmwareReleaseRepository = String.fromEnvironment(
  'FIRMWARE_RELEASE_REPO',
  defaultValue: 'QiYueYiya/car-assistant-firmware',
);

/// 固件发布/校验错误；`code` 为稳定原因字符串。
class FirmwareReleaseException implements Exception {
  const FirmwareReleaseException(this.code);

  final String code;

  @override
  String toString() => 'FirmwareReleaseException($code)';
}

/// 固件下载取消令牌：取消后传输层尽快中止读取并丢弃结果。
class FirmwareDownloadCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
  void throwIfCancelled() {
    if (_cancelled) throw const FirmwareReleaseException('cancelled');
  }
}

/// 校验 zip 中央目录：限制条目数量、名称、加密标志与解压后总大小，防 zip 炸弹。
void _validateZipDirectory(Uint8List bytes) {
  if (bytes.length < 22) throw const FirmwareReleaseException('invalid_zip');
  final int minPos = bytes.length > 65557 ? bytes.length - 65557 : 0;
  int eocd = -1;
  for (int i = bytes.length - 22; i >= minPos; i--) {
    if (bytes[i] == 0x50 && bytes[i + 1] == 0x4b && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw const FirmwareReleaseException('invalid_zip');
  final ByteData view = ByteData.sublistView(bytes);
  final int totalEntries = view.getUint16(eocd + 10, Endian.little);
  final int cdSize = view.getUint32(eocd + 12, Endian.little);
  final int cdOffset = view.getUint32(eocd + 16, Endian.little);
  if (totalEntries == 0 || totalEntries > 8 || cdOffset + cdSize > bytes.length) {
    throw const FirmwareReleaseException('invalid_zip');
  }
  int pos = cdOffset;
  int unpackedTotal = 0;
  final Set<String> seen = <String>{};
  for (int i = 0; i < totalEntries; i++) {
    if (pos + 46 > bytes.length) throw const FirmwareReleaseException('invalid_zip');
    if (view.getUint32(pos, Endian.little) != 0x02014b50) {
      throw const FirmwareReleaseException('invalid_zip');
    }
    final int flags = view.getUint16(pos + 8, Endian.little);
    if (flags & 0x1 != 0) throw const FirmwareReleaseException('invalid_zip');
    final int compressed = view.getUint32(pos + 20, Endian.little);
    final int uncompressed = view.getUint32(pos + 24, Endian.little);
    final int nameLen = view.getUint16(pos + 28, Endian.little);
    final int extraLen = view.getUint16(pos + 30, Endian.little);
    final int commentLen = view.getUint16(pos + 32, Endian.little);
    if (pos + 46 + nameLen > bytes.length) throw const FirmwareReleaseException('invalid_zip');
    String name = utf8.decode(bytes.sublist(pos + 46, pos + 46 + nameLen), allowMalformed: true)
        .replaceAll('\\', '/');
    if (name.startsWith('./')) name = name.substring(2);
    if (name.endsWith('/')) throw const FirmwareReleaseException('invalid_zip');
    if (seen.contains(name)) throw const FirmwareReleaseException('invalid_zip');
    seen.add(name);
    if (compressed == 0xFFFFFFFF || uncompressed == 0xFFFFFFFF) {
      throw const FirmwareReleaseException('invalid_zip');
    }
    if (name == kFirmwareManifestName) {
      if (uncompressed <= 0 || uncompressed > kMaxFirmwareManifestBytes) {
        throw const FirmwareReleaseException('invalid_manifest');
      }
    } else if (name == kFirmwareImageName) {
      if (uncompressed <= 0 || uncompressed > kFirmwareAppPartitionSize) {
        throw const FirmwareReleaseException('package_too_large');
      }
    } else if (name == kFirmwareBootloaderName) {
      if (uncompressed <= 0 || uncompressed > kFirmwareBootloaderMaxSize) {
        throw const FirmwareReleaseException('package_too_large');
      }
    } else if (name == kFirmwarePartitionTableName) {
      if (uncompressed <= 0 || uncompressed > kFirmwarePartitionTableMaxSize) {
        throw const FirmwareReleaseException('package_too_large');
      }
    } else if (name == kFirmwareSignatureName) {
      if (uncompressed != 64) {
        throw const FirmwareReleaseException('invalid_signature');
      }
    } else {
      throw const FirmwareReleaseException('invalid_zip');
    }
    unpackedTotal += uncompressed;
    if (unpackedTotal > kMaxFirmwareUnpackedBytes) {
      throw const FirmwareReleaseException('package_too_large');
    }
    pos += 46 + nameLen + extraLen + commentLen;
  }
}

/// 归一化 Release 标签版本（去掉可选的 v/V 前缀）。
String normalizeFirmwareVersionTag(String tag) {
  final String trimmed = tag.trim();
  if (trimmed.startsWith('v') || trimmed.startsWith('V')) return trimmed.substring(1);
  return trimmed;
}

/// 解析版本号 `major.minor.patch` 为数值编码（与 manifest.version_code 一致）。
int firmwareVersionCode(String version) {
  final RegExpMatch? match = RegExp(r'^[vV]?(\d+)\.(\d+)\.(\d+)').firstMatch(version.trim());
  if (match == null) return 0;
  final int major = int.parse(match.group(1)!);
  final int minor = int.parse(match.group(2)!);
  final int patch = int.parse(match.group(3)!);
  return major * 10000 + minor * 100 + patch;
}

/// 固件清单中的辅助镜像描述（bootloader / 分区表）。
class FirmwareImageMeta {
  const FirmwareImageMeta({
    required this.filename,
    required this.offset,
    required this.size,
    required this.sha256,
  });

  final String filename;
  final int offset;
  final int size;
  final String sha256;
}

/// manifest.json 解析结果。
class FirmwareManifest {
  const FirmwareManifest({
    required this.schema,
    required this.project,
    required this.board,
    required this.version,
    required this.versionCode,
    required this.filename,
    required this.size,
    required this.sha256,
    required this.bootloader,
    required this.partitionTable,
    required this.buildTime,
    required this.minAppVersion,
    required this.changelog,
  });

  final int schema;
  final String project;
  final String board;
  final String version;
  final int versionCode;
  final String filename;
  final int size;
  final String sha256;
  final FirmwareImageMeta bootloader;
  final FirmwareImageMeta partitionTable;
  final String buildTime;
  final String minAppVersion;
  final List<String> changelog;

  factory FirmwareManifest.fromJson(Map<String, dynamic> json) {
    if (json['schema'] != kFirmwareManifestSchema) {
      throw const FirmwareReleaseException('unsupported_manifest_schema');
    }
    if (json['project'] != kFirmwareReleaseProject) {
      throw const FirmwareReleaseException('project_mismatch');
    }
    String requireString(String key) {
      final Object? value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw const FirmwareReleaseException('invalid_manifest');
      }
      return value.trim();
    }

    FirmwareImageMeta parseImage(
      String key, {
      required String expectedFilename,
      required int expectedOffset,
      required int maxSize,
    }) {
      final Object? raw = json[key];
      if (raw is! Map) {
        throw const FirmwareReleaseException('invalid_manifest');
      }
      final Object? filename = raw['filename'];
      final Object? offset = raw['offset'];
      final Object? size = raw['size'];
      final Object? digest = raw['sha256'];
      if (filename != expectedFilename ||
          offset is! int ||
          offset != expectedOffset ||
          size is! int ||
          size <= 0 ||
          size > maxSize ||
          digest is! String ||
          !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(digest)) {
        throw const FirmwareReleaseException('invalid_manifest');
      }
      return FirmwareImageMeta(
        filename: expectedFilename,
        offset: offset,
        size: size,
        sha256: digest.toLowerCase(),
      );
    }

    final String board = requireString('board').toLowerCase();
    if (!kFirmwareBoards.contains(board)) {
      throw const FirmwareReleaseException('invalid_manifest');
    }
    final String version = requireString('version');
    if (firmwareVersionCode(version) <= 0) {
      throw const FirmwareReleaseException('invalid_manifest');
    }
    final Object? rawVersionCode = json['version_code'];
    if (rawVersionCode is! int || rawVersionCode <= 0) {
      throw const FirmwareReleaseException('invalid_manifest');
    }
    if (rawVersionCode != firmwareVersionCode(version)) {
      throw const FirmwareReleaseException('version_code_mismatch');
    }
    final String filename = requireString('filename');
    if (filename != kFirmwareImageName) {
      throw const FirmwareReleaseException('invalid_manifest');
    }
    final Object? rawSize = json['size'];
    if (rawSize is! int || rawSize <= 0 || rawSize > kFirmwareAppPartitionSize) {
      throw const FirmwareReleaseException('invalid_manifest');
    }
    final String sha256Hex = requireString('sha256').toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256Hex)) {
      throw const FirmwareReleaseException('invalid_manifest');
    }
    final FirmwareImageMeta bootloader = parseImage(
      'bootloader',
      expectedFilename: kFirmwareBootloaderName,
      expectedOffset: kFirmwareBootloaderOffset,
      maxSize: kFirmwareBootloaderMaxSize,
    );
    final FirmwareImageMeta partitionTable = parseImage(
      'partition_table',
      expectedFilename: kFirmwarePartitionTableName,
      expectedOffset: kFirmwarePartitionTableOffset,
      maxSize: kFirmwarePartitionTableMaxSize,
    );
    final String buildTime = requireString('build_time');
    if (DateTime.tryParse(buildTime) == null) {
      throw const FirmwareReleaseException('invalid_manifest');
    }
    final String minAppVersion = requireString('min_app_version');
    if (firmwareVersionCode(minAppVersion) <= 0) {
      throw const FirmwareReleaseException('invalid_manifest');
    }
    final Object? rawChangelog = json['changelog'];
    if (rawChangelog is! List) {
      throw const FirmwareReleaseException('invalid_manifest');
    }
    final List<String> changelog = <String>[];
    for (final Object? line in rawChangelog) {
      if (line is! String) {
        throw const FirmwareReleaseException('invalid_manifest');
      }
      changelog.add(line);
    }
    return FirmwareManifest(
      schema: kFirmwareManifestSchema,
      project: kFirmwareReleaseProject,
      board: board,
      version: version,
      versionCode: rawVersionCode,
      filename: filename,
      size: rawSize,
      sha256: sha256Hex,
      bootloader: bootloader,
      partitionTable: partitionTable,
      buildTime: buildTime,
      minAppVersion: minAppVersion,
      changelog: List<String>.unmodifiable(changelog),
    );
  }
}

/// 下载并完成两层校验后的云端固件包。
class FirmwareReleasePackage {
  const FirmwareReleasePackage({
    required this.manifest,
    required this.firmware,
    required this.bootloader,
    required this.partitionTable,
    required this.manifestBytes,
    required this.signature,
    required this.releaseTag,
    required this.zipAssetName,
    required this.packageSha256,
  });

  final FirmwareManifest manifest;
  final Uint8List firmware;
  final Uint8List bootloader;
  final Uint8List partitionTable;

  /// zip 内 manifest.json 的原始字节（写入前复验签名用）。
  final Uint8List manifestBytes;

  /// zip 内 manifest.sig 的原始 64 字节 Ed25519 签名。
  final Uint8List signature;
  final String releaseTag;
  final String zipAssetName;
  final String packageSha256;
}

/// 解析 release 层的 `SHA256SUMS.txt`（`<hash>  <filename>`）。
Map<String, String> parseSha256Sums(String text) {
  final Map<String, String> result = <String, String>{};
  final RegExp linePattern = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$');
  for (final String raw in const LineSplitter().convert(text)) {
    final String line = raw.trim();
    if (line.isEmpty) continue;
    final RegExpMatch? match = linePattern.firstMatch(line);
    if (match == null) continue;
    result[match.group(2)!.trim()] = match.group(1)!.toLowerCase();
  }
  return result;
}

/// 校验 `firmware.bin` 的大小与 SHA-256 是否与 manifest 一致。
void verifyFirmwareIntegrity(FirmwareManifest manifest, List<int> firmware) {
  if (firmware.length != manifest.size) {
    throw const FirmwareReleaseException('firmware_size_mismatch');
  }
  final String digest = sha256.convert(firmware).toString().toLowerCase();
  if (digest != manifest.sha256) {
    throw const FirmwareReleaseException('firmware_checksum_mismatch');
  }
}

/// 校验辅助镜像（bootloader / 分区表）的大小与 SHA-256。
void verifyImageMetaIntegrity(
  FirmwareImageMeta meta,
  Uint8List bytes, {
  required String sizeCode,
  required String checksumCode,
}) {
  if (bytes.length != meta.size) {
    throw FirmwareReleaseException(sizeCode);
  }
  final String digest = sha256.convert(bytes).toString().toLowerCase();
  if (digest != meta.sha256) {
    throw FirmwareReleaseException(checksumCode);
  }
}

/// 校验 bootloader 为对应芯片的 ESP32 镜像（0xE9 魔数 + 镜像头芯片 ID）。
void verifyBootloaderImage(FirmwareImageMeta meta, Uint8List bytes, String board) {
  final int? expectedChipId = kFirmwareBoardChipIds[board];
  if (expectedChipId == null) {
    throw const FirmwareReleaseException('unsupported_board');
  }
  if (bytes.length < 24 || bytes[0] != 0xE9) {
    throw const FirmwareReleaseException('invalid_bootloader');
  }
  final int chipId = bytes[12] | (bytes[13] << 8);
  if (chipId != expectedChipId) {
    throw const FirmwareReleaseException('invalid_bootloader');
  }
}

/// 校验分区表标头（0xAA 0x50）。
void verifyPartitionTableImage(Uint8List bytes) {
  if (bytes.length < 32 || bytes[0] != 0xAA || bytes[1] != 0x50) {
    throw const FirmwareReleaseException('invalid_partition_table');
  }
}

/// 校验 app 镜像为对应芯片的 ESP32 镜像（0xE9 魔数 + 镜像头芯片 ID）。
void verifyFirmwareImage(Uint8List bytes, String board) {
  final int? expectedChipId = kFirmwareBoardChipIds[board];
  if (expectedChipId == null) {
    throw const FirmwareReleaseException('unsupported_board');
  }
  if (bytes.length < 24 || bytes[0] != 0xE9) {
    throw const FirmwareReleaseException('invalid_firmware_image');
  }
  final int chipId = bytes[12] | (bytes[13] << 8);
  if (chipId != expectedChipId) {
    throw const FirmwareReleaseException('invalid_firmware_image');
  }
}

String sha256HexOfBytes(List<int> bytes) => sha256.convert(bytes).toString();

/// 验证 manifest.json 原始字节的 Ed25519 签名（manifest.sig 为 64 字节原始签名）。
void verifyManifestSignature(
  List<int> manifestBytes,
  List<int> signature, {
  String publicKeyHex = kFirmwareSigningPublicKeyHex,
  String algorithm = kFirmwareSignatureAlgorithm,
}) {
  if (algorithm != 'ed25519') {
    throw const FirmwareReleaseException('invalid_signature');
  }
  if (signature.length != 64) {
    throw const FirmwareReleaseException('invalid_signature');
  }
  final String cleanKey = publicKeyHex.trim().toLowerCase();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(cleanKey)) {
    throw const FirmwareReleaseException('invalid_signature');
  }
  final Uint8List publicKey = Uint8List.fromList(<int>[
    for (int i = 0; i < cleanKey.length; i += 2) int.parse(cleanKey.substring(i, i + 2), radix: 16),
  ]);
  bool ok;
  try {
    ok = ed.verify(
      ed.PublicKey(publicKey),
      Uint8List.fromList(manifestBytes),
      Uint8List.fromList(signature),
    );
  } catch (_) {
    throw const FirmwareReleaseException('invalid_signature');
  }
  if (!ok) {
    throw const FirmwareReleaseException('invalid_signature');
  }
}

/// 解压 GitHub Release 固件 zip，读取 manifest.json、manifest.sig 与 firmware.bin 并完成签名/固件级校验。
///
/// 云端下载与本地选择的 zip 共用此逻辑；包级校验（release 层 SHA256SUMS.txt）
/// 仅由云端下载路径在下载完 zip 后执行。
FirmwareReleasePackage unpackFirmwareZip(
  List<int> zipBytes, {
  required String zipName,
  required String expectedBoard,
  String appVersion = kAppVersion,
  String signingPublicKeyHex = kFirmwareSigningPublicKeyHex,
}) {
  if (zipBytes.length > kMaxFirmwareZipBytes) {
    throw const FirmwareReleaseException('package_too_large');
  }
  final Uint8List zipData = zipBytes is Uint8List ? zipBytes : Uint8List.fromList(zipBytes);
  _validateZipDirectory(zipData);
  final String normalizedBoard = expectedBoard.trim().toLowerCase();
  if (!kFirmwareBoards.contains(normalizedBoard)) {
    throw const FirmwareReleaseException('unsupported_board');
  }
  final RegExpMatch? nameMatch = matchFirmwareZipName(zipName);
  if (nameMatch == null) {
    throw const FirmwareReleaseException('invalid_package_name');
  }
  final String assetVersion = nameMatch.group(1)!;
  if (nameMatch.group(2)! != normalizedBoard) {
    throw const FirmwareReleaseException('board_mismatch');
  }

  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(zipData, verify: true);
  } catch (_) {
    throw const FirmwareReleaseException('invalid_zip');
  }
  final Map<String, ArchiveFile> files = <String, ArchiveFile>{};
  for (final ArchiveFile file in archive.files) {
    if (!file.isFile) continue;
    String name = file.name.replaceAll('\\', '/');
    if (name.startsWith('./')) name = name.substring(2);
    files[name] = file;
  }
  if (files.keys.any((String name) =>
      name != kFirmwareManifestName &&
      name != kFirmwareImageName &&
      name != kFirmwareBootloaderName &&
      name != kFirmwarePartitionTableName &&
      name != kFirmwareSignatureName)) {
    throw const FirmwareReleaseException('invalid_zip');
  }
  final ArchiveFile? manifestFile = files[kFirmwareManifestName];
  if (manifestFile == null) {
    throw const FirmwareReleaseException('manifest_missing');
  }
  if (manifestFile.size > kMaxFirmwareManifestBytes) {
    throw const FirmwareReleaseException('invalid_manifest');
  }
  final ArchiveFile? signatureFile = files[kFirmwareSignatureName];
  if (signatureFile == null) {
    throw const FirmwareReleaseException('missing_signature');
  }
  if (signatureFile.size != 64) {
    throw const FirmwareReleaseException('invalid_signature');
  }
  final Uint8List manifestBytes = _archiveFileBytes(manifestFile);
  final Uint8List signature = _archiveFileBytes(signatureFile);
  if (signature.length != 64) {
    throw const FirmwareReleaseException('invalid_signature');
  }
  verifyManifestSignature(manifestBytes, signature, publicKeyHex: signingPublicKeyHex);
  late Map<String, dynamic> manifestJson;
  try {
    final Object? decoded = jsonDecode(utf8.decode(manifestBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FirmwareReleaseException('invalid_manifest');
    }
    manifestJson = decoded;
  } on FirmwareReleaseException {
    rethrow;
  } catch (_) {
    throw const FirmwareReleaseException('invalid_manifest');
  }
  final FirmwareManifest manifest = FirmwareManifest.fromJson(manifestJson);
  if (manifest.board != normalizedBoard) {
    throw const FirmwareReleaseException('board_mismatch');
  }
  final String normalizedAssetVersion = assetVersion.startsWith('v') || assetVersion.startsWith('V')
      ? assetVersion.substring(1)
      : assetVersion;
  final String normalizedManifestVersion = manifest.version.startsWith('v') || manifest.version.startsWith('V')
      ? manifest.version.substring(1)
      : manifest.version;
  if (normalizedAssetVersion != normalizedManifestVersion) {
    throw const FirmwareReleaseException('manifest_version_mismatch');
  }
  if (firmwareVersionCode(appVersion) < firmwareVersionCode(manifest.minAppVersion)) {
    throw const FirmwareReleaseException('app_version_too_low');
  }
  final ArchiveFile? firmwareFile = files[manifest.filename];
  if (firmwareFile == null) {
    throw const FirmwareReleaseException('firmware_missing');
  }
  if (firmwareFile.size > kFirmwareAppPartitionSize) {
    throw const FirmwareReleaseException('package_too_large');
  }
  final ArchiveFile? bootloaderFile = files[manifest.bootloader.filename];
  if (bootloaderFile == null) {
    throw const FirmwareReleaseException('bootloader_missing');
  }
  if (bootloaderFile.size > kFirmwareBootloaderMaxSize) {
    throw const FirmwareReleaseException('package_too_large');
  }
  final ArchiveFile? partitionTableFile = files[manifest.partitionTable.filename];
  if (partitionTableFile == null) {
    throw const FirmwareReleaseException('partition_table_missing');
  }
  if (partitionTableFile.size > kFirmwarePartitionTableMaxSize) {
    throw const FirmwareReleaseException('package_too_large');
  }
  final Uint8List firmware = _archiveFileBytes(firmwareFile);
  final Uint8List bootloader = _archiveFileBytes(bootloaderFile);
  final Uint8List partitionTable = _archiveFileBytes(partitionTableFile);
  verifyFirmwareIntegrity(manifest, firmware);
  verifyFirmwareImage(firmware, normalizedBoard);
  verifyImageMetaIntegrity(
    manifest.bootloader,
    bootloader,
    sizeCode: 'bootloader_size_mismatch',
    checksumCode: 'bootloader_checksum_mismatch',
  );
  verifyBootloaderImage(manifest.bootloader, bootloader, normalizedBoard);
  verifyImageMetaIntegrity(
    manifest.partitionTable,
    partitionTable,
    sizeCode: 'partition_table_size_mismatch',
    checksumCode: 'partition_table_checksum_mismatch',
  );
  verifyPartitionTableImage(partitionTable);
  return FirmwareReleasePackage(
    manifest: manifest,
    firmware: firmware,
    bootloader: bootloader,
    partitionTable: partitionTable,
    manifestBytes: manifestBytes,
    signature: signature,
    releaseTag: '',
    zipAssetName: zipName,
    packageSha256: sha256HexOfBytes(zipBytes),
  );
}

Uint8List _archiveFileBytes(ArchiveFile file) {
  final dynamic content = file.content;
  if (content is Uint8List) return content;
  if (content is List<int>) return Uint8List.fromList(content);
  throw const FirmwareReleaseException('invalid_zip');
}

/// 网络传输抽象，便于测试注入 GitHub API / 资源下载。
abstract class FirmwareReleaseTransport {
  Future<String> getText(Uri uri);
  Future<Uint8List> getBytes(
    Uri uri, {
    int? maxBytes,
    FirmwareDownloadCancelToken? cancelToken,
    void Function(int received, int? total)? onProgress,
  });
}

/// 基于 `dart:io` HttpClient 的默认实现。
class HttpFirmwareReleaseTransport implements FirmwareReleaseTransport {
  HttpFirmwareReleaseTransport({
    this.timeout = const Duration(seconds: 20),
    this.userAgent = 'car-assistant/$kAppVersion',
  });

  final Duration timeout;
  final String userAgent;

  @override
  Future<String> getText(Uri uri) async {
    final Uint8List bytes = await getBytes(uri);
    try {
      return utf8.decode(bytes);
    } catch (_) {
      throw const FirmwareReleaseException('invalid_response');
    }
  }

  @override
  Future<Uint8List> getBytes(
    Uri uri, {
    int? maxBytes,
    FirmwareDownloadCancelToken? cancelToken,
    void Function(int received, int? total)? onProgress,
  }) async {
    cancelToken?.throwIfCancelled();
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    try {
      final HttpClientRequest request = await client.getUrl(uri).timeout(timeout);
      request.followRedirects = true;
      request.maxRedirects = 5;
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json, application/octet-stream');
      final HttpClientResponse response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw FirmwareReleaseException(response.statusCode == HttpStatus.notFound ? 'release_not_found' : 'http_${response.statusCode}');
      }
      final int? total = response.contentLength > 0 ? response.contentLength : null;
      if (maxBytes != null && total != null && total > maxBytes) {
        throw const FirmwareReleaseException('package_too_large');
      }
      final BytesBuilder builder = BytesBuilder(copy: false);
      int received = 0;
      await for (final List<int> chunk in response.timeout(timeout)) {
        cancelToken?.throwIfCancelled();
        received += chunk.length;
        if (maxBytes != null && received > maxBytes) {
          throw const FirmwareReleaseException('package_too_large');
        }
        builder.add(chunk);
        onProgress?.call(received, total);
      }
      cancelToken?.throwIfCancelled();
      return builder.takeBytes();
    } on FirmwareReleaseException {
      rethrow;
    } on TimeoutException {
      throw const FirmwareReleaseException('network_timeout');
    } on SocketException {
      throw const FirmwareReleaseException('network_error');
    } on HttpException {
      throw const FirmwareReleaseException('network_error');
    } catch (e) {
      if (e is FirmwareReleaseException) rethrow;
      throw const FirmwareReleaseException('download_failed');
    } finally {
      client.close(force: true);
    }
  }
}

/// GitHub Release 最新固件元数据：检查更新阶段只读取标签与资产信息，不下载压缩包。
class FirmwareReleaseInfo {
  const FirmwareReleaseInfo({
    required this.releaseTag,
    required this.board,
    required this.version,
    required this.versionCode,
    required this.zipAssetName,
    required this.zipUri,
    required this.sumsUri,
    required this.zipSize,
    required this.changelog,
  });

  /// Release 原始标签（例如 `v1.2.3`）。
  final String releaseTag;
  final String board;

  /// 归一化后的标签版本（去掉可选的 v/V 前缀）。
  final String version;
  final int versionCode;
  final String zipAssetName;
  final Uri zipUri;
  final Uri sumsUri;

  /// Release 资产大小（字节，未知为 0）。
  final int zipSize;
  final List<String> changelog;
}

/// GitHub Release 固件查询、下载、解压与两层校验。
class FirmwareReleaseService {
  FirmwareReleaseService({
    FirmwareReleaseTransport? transport,
    this.repository = kFirmwareReleaseRepository,
    this.appVersion = kAppVersion,
    this.apiBase = 'https://api.github.com',
    this.signingPublicKeyHex = kFirmwareSigningPublicKeyHex,
  }) : _transport = transport ?? HttpFirmwareReleaseTransport();

  final FirmwareReleaseTransport _transport;
  final String repository;
  final String appVersion;
  final String apiBase;

  /// 验签公钥（默认内置契约公钥；测试可注入测试公钥）。
  final String signingPublicKeyHex;

  /// 仅查询最新 Release 的标签与资产元数据（不下载压缩包）：
  /// 标签版本直接用于与设备当前固件版本比对；资产须与板型及标签版本一致。
  Future<FirmwareReleaseInfo> fetchLatestReleaseInfo({required String board}) async {
    final String normalizedBoard = board.trim().toLowerCase();
    if (!kFirmwareBoards.contains(normalizedBoard)) {
      throw const FirmwareReleaseException('unsupported_board');
    }
    final Uri releaseUri = Uri.parse('${apiBase.replaceAll(RegExp(r'/$'), '')}/repos/$repository/releases/latest');
    late Map<String, dynamic> release;
    try {
      final Object? decoded = jsonDecode(await _transport.getText(releaseUri));
      if (decoded is! Map<String, dynamic>) {
        throw const FirmwareReleaseException('invalid_release');
      }
      release = decoded;
    } on FirmwareReleaseException {
      rethrow;
    } catch (_) {
      throw const FirmwareReleaseException('invalid_release');
    }

    final String releaseTag = release['tag_name'] is String ? (release['tag_name'] as String).trim() : '';
    final String tagVersion = normalizeFirmwareVersionTag(releaseTag);
    final int tagVersionCode = firmwareVersionCode(releaseTag);
    if (releaseTag.isEmpty || tagVersion.isEmpty || tagVersionCode <= 0) {
      throw const FirmwareReleaseException('invalid_release');
    }

    final Map<String, Uri> assets = <String, Uri>{};
    final Map<String, int> assetSizes = <String, int>{};
    final Object? rawAssets = release['assets'];
    if (rawAssets is List) {
      for (final Object? rawAsset in rawAssets) {
        if (rawAsset is! Map) continue;
        final Object? name = rawAsset['name'];
        final Object? url = rawAsset['browser_download_url'];
        if (name is String && url is String && url.isNotEmpty) {
          final Uri? uri = Uri.tryParse(url);
          if (uri != null) {
            assets[name] = uri;
            final Object? size = rawAsset['size'];
            if (size is int && size > 0) assetSizes[name] = size;
          }
        }
      }
    }
    final Uri? sumsUri = assets[kSha256SumsAssetName];
    if (sumsUri == null) {
      throw const FirmwareReleaseException('checksum_file_missing');
    }

    String? zipName;
    for (final String name in assets.keys) {
      final RegExpMatch? match = matchFirmwareZipName(name);
      if (match == null || match.group(2) != normalizedBoard) continue;
      if (normalizeFirmwareVersionTag(match.group(1)!) != tagVersion) continue;
      zipName = name;
      break;
    }
    if (zipName == null) {
      throw const FirmwareReleaseException('release_asset_missing');
    }

    return FirmwareReleaseInfo(
      releaseTag: releaseTag,
      board: normalizedBoard,
      version: tagVersion,
      versionCode: tagVersionCode,
      zipAssetName: zipName,
      zipUri: assets[zipName]!,
      sumsUri: sumsUri,
      zipSize: assetSizes[zipName] ?? 0,
      changelog: parseReleaseChangelog(release['body']),
    );
  }

  /// 下载指定 Release 固件压缩包并完成包级校验、解压与签名/镜像级校验。
  Future<FirmwareReleasePackage> downloadReleasePackage(
    FirmwareReleaseInfo info, {
    FirmwareDownloadCancelToken? cancelToken,
    void Function(int received, int? total)? onProgress,
  }) async {
    cancelToken?.throwIfCancelled();
    // 1) 包级校验：下载 zip 后用 release 层 SHA256SUMS.txt 校验。
    final String sumsText = await _transport.getText(info.sumsUri);
    final String? expectedZipHash = parseSha256Sums(sumsText)[info.zipAssetName];
    if (expectedZipHash == null) {
      throw const FirmwareReleaseException('package_checksum_missing');
    }
    final Uint8List zipBytes = await _transport.getBytes(
      info.zipUri,
      maxBytes: kMaxFirmwareZipBytes,
      cancelToken: cancelToken,
      onProgress: onProgress,
    );
    cancelToken?.throwIfCancelled();
    final String actualZipHash = sha256HexOfBytes(zipBytes);
    if (actualZipHash != expectedZipHash) {
      throw const FirmwareReleaseException('package_checksum_mismatch');
    }

    // 2) 解压 zip，读取 manifest.json 与全部镜像，完成签名/镜像级校验。
    final FirmwareReleasePackage package = unpackFirmwareZip(
      zipBytes,
      zipName: info.zipAssetName,
      expectedBoard: info.board,
      appVersion: appVersion,
      signingPublicKeyHex: signingPublicKeyHex,
    );
    if (package.manifest.versionCode != info.versionCode) {
      throw const FirmwareReleaseException('manifest_version_mismatch');
    }
    return FirmwareReleasePackage(
      manifest: package.manifest,
      firmware: package.firmware,
      bootloader: package.bootloader,
      partitionTable: package.partitionTable,
      manifestBytes: package.manifestBytes,
      signature: package.signature,
      releaseTag: info.releaseTag,
      zipAssetName: info.zipAssetName,
      packageSha256: actualZipHash,
    );
  }

  /// 查询最新 Release 并直接下载校验完整固件包（检查 + 下载一步完成）。
  ///
  /// 仅支持仓库最新正式 Release（不做历史版本回溯）：`/releases/latest` 缺少当前板型资产或
  /// `SHA256SUMS.txt` 时返回 `release_asset_missing` / `checksum_file_missing`。
  Future<FirmwareReleasePackage> fetchLatestForBoard({
    required String board,
    FirmwareDownloadCancelToken? cancelToken,
    void Function(int received, int? total)? onProgress,
  }) async {
    final FirmwareReleaseInfo info = await fetchLatestReleaseInfo(board: board);
    return downloadReleasePackage(info, cancelToken: cancelToken, onProgress: onProgress);
  }
}

/// 解析 Release body 为更新日志行（最多 80 行 / 4000 字符）。
List<String> parseReleaseChangelog(Object? body) {
  if (body is! String || body.trim().isEmpty) return const <String>[];
  final List<String> lines = <String>[];
  int total = 0;
  for (final String raw in const LineSplitter().convert(body)) {
    final String line = raw.trim();
    if (line.isEmpty) continue;
    if (lines.length >= 80) break;
    final int remaining = 4000 - total;
    if (remaining <= 0) break;
    if (line.length > remaining) {
      lines.add(line.substring(0, remaining));
      break;
    }
    lines.add(line);
    total += line.length;
  }
  return List<String>.unmodifiable(lines);
}
