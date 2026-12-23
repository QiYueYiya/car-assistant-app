// GENERATED FILE - DO NOT EDIT.
// 来源：byd-control-console/release_contract.json（sha256: 0c1c6a40b1ed07e6c2497d35ec5d0f11f2a9e0dc240e85d47567b30fcd417474）
// 重新生成：python tool/sync_firmware_contract.py

/// 发布契约内容指纹，用于校验生成文件是否与契约同步。
const String kFirmwareContractSha256 = '0c1c6a40b1ed07e6c2497d35ec5d0f11f2a9e0dc240e85d47567b30fcd417474';

/// 发布契约 JSON 原文（供一致性测试核对生成常量；请勿手工修改）。
const String kFirmwareContractJson = r'''{
  "schema": 1,
  "project": "car-assistant",
  "zip_prefix": "car-assistant-firmware",
  "firmware_filename": "firmware.bin",
  "manifest_filename": "manifest.json",
  "sha256sums_filename": "SHA256SUMS.txt",
  "boards": [
    "esp32c3",
    "esp32s3"
  ],
  "board_envs": {
    "esp32c3": "esp32c3",
    "esp32s3": "esp32s3"
  },
  "signature_filename": "manifest.sig",
  "signature_algorithm": "ed25519",
  "signing_key_id": "1b4ed6b04e7e18a4",
  "signing_public_key_hex": "c84c257926d0289c5930105c654759e4d73e46aaf8be7ee9708c94f9d65fa135"
}
''';

/// manifest.json schema 版本。
const int kFirmwareManifestSchema = 1;

/// 固件发布项目标识。
const String kFirmwareReleaseProject = 'car-assistant';

/// GitHub Release 固件 zip 前缀。
const String kFirmwareZipPrefix = 'car-assistant-firmware';

/// zip 内固件镜像文件名。
const String kFirmwareImageName = 'firmware.bin';

/// zip 内清单文件名。
const String kFirmwareManifestName = 'manifest.json';

/// Release 校验和文件名。
const String kSha256SumsAssetName = 'SHA256SUMS.txt';

/// zip 内清单签名文件名（原始 64 字节 Ed25519 签名）。
const String kFirmwareSignatureName = 'manifest.sig';

/// 清单签名算法。
const String kFirmwareSignatureAlgorithm = 'ed25519';

/// 签名密钥 ID（SHA-256(raw public key) 前 16 位十六进制）。
const String kFirmwareSigningKeyId = '1b4ed6b04e7e18a4';

/// APP 内置验签公钥（32 字节 Ed25519 原始公钥的十六进制）。
const String kFirmwareSigningPublicKeyHex = 'c84c257926d0289c5930105c654759e4d73e46aaf8be7ee9708c94f9d65fa135';

/// 支持的板型（manifest.board / zip 后缀）。
const List<String> kFirmwareBoards = <String>['esp32c3', 'esp32s3'];

/// 板型到 PlatformIO 环境的映射。
const Map<String, String> kFirmwareBoardEnvs = <String, String>{
  'esp32c3': 'esp32c3',
  'esp32s3': 'esp32s3',
};
