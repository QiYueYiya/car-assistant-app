// GENERATED FILE - DO NOT EDIT.
// 来源：car-assistant-firmware/release_contract.json（sha256: 49e7dbd4a701a3d89f6350418357ee245c4d49f2d9e9954f9e4fe791afe6bf09）
// 重新生成：python tool/sync_firmware_contract.py

/// 发布契约内容指纹，用于校验生成文件是否与契约同步。
const String kFirmwareContractSha256 = '49e7dbd4a701a3d89f6350418357ee245c4d49f2d9e9954f9e4fe791afe6bf09';

/// 发布契约 JSON 原文（供一致性测试核对生成常量；请勿手工修改）。
const String kFirmwareContractJson = r'''{
  "schema": 1,
  "project": "car-assistant",
  "zip_prefix": "car-assistant-firmware",
  "firmware_filename": "firmware.bin",
  "bootloader_filename": "bootloader.bin",
  "partition_table_filename": "partitions.bin",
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
  "board_chip_ids": {
    "esp32c3": 5,
    "esp32s3": 9
  },
  "bootloader_offset": 0,
  "bootloader_max_size": 32768,
  "partition_table_offset": 32768,
  "partition_table_max_size": 4096,
  "otadata_offset": 57344,
  "otadata_size": 8192,
  "app_offset": 65536,
  "app_partition_size": 1966080,
  "flash_mode": "dio",
  "flash_freq": "80m",
  "flash_size": "4MB",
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

/// zip 内引导程序文件名。
const String kFirmwareBootloaderName = 'bootloader.bin';

/// zip 内分区表文件名。
const String kFirmwarePartitionTableName = 'partitions.bin';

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

/// 板型到 ESP32 镜像头芯片 ID 的映射。
const Map<String, int> kFirmwareBoardChipIds = <String, int>{
  'esp32c3': 5,
  'esp32s3': 9,
};

/// 引导程序写入偏移（0x0）。
const int kFirmwareBootloaderOffset = 0x0;

/// 引导程序最大长度（0x8000）。
const int kFirmwareBootloaderMaxSize = 0x8000;

/// 分区表写入偏移（0x8000）。
const int kFirmwarePartitionTableOffset = 0x8000;

/// 分区表最大长度（0x1000）。
const int kFirmwarePartitionTableMaxSize = 0x1000;

/// otadata 分区偏移（0xE000）。
const int kFirmwareOtaDataOffset = 0xE000;

/// otadata 分区长度（0x2000）。
const int kFirmwareOtaDataSize = 0x2000;

/// app 分区写入偏移（0x10000）。
const int kFirmwareAppOffset = 0x10000;

/// app 分区容量（0x1E0000）。
const int kFirmwareAppPartitionSize = 0x1E0000;

/// USB 刷写使用的 Flash 模式。
const String kFirmwareFlashMode = 'dio';

/// USB 刷写使用的 Flash 频率。
const String kFirmwareFlashFreq = '80m';

/// USB 刷写使用的 Flash 容量。
const String kFirmwareFlashSize = '4MB';
