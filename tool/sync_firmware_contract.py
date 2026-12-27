#!/usr/bin/env python3
"""由固件仓 release_contract.json 生成 APP 侧契约常量 lib/core/ota/firmware_contract.g.dart。"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path


def dart_hex(value: int) -> str:
    return f"0x{value:X}"


def render(contract_text: str, contract: dict) -> str:
    digest = hashlib.sha256(contract_text.encode("utf-8")).hexdigest()
    boards = contract["boards"]
    board_envs = contract["board_envs"]
    chip_ids = contract["board_chip_ids"]

    lines: list[str] = []
    lines.append("// GENERATED FILE - DO NOT EDIT.")
    lines.append(f"// 来源：car-assistant-firmware/release_contract.json（sha256: {digest}）")
    lines.append("// 重新生成：python tool/sync_firmware_contract.py")
    lines.append("")
    lines.append("/// 发布契约内容指纹，用于校验生成文件是否与契约同步。")
    lines.append(f"const String kFirmwareContractSha256 = '{digest}';")
    lines.append("")
    lines.append("/// 发布契约 JSON 原文（供一致性测试核对生成常量；请勿手工修改）。")
    lines.append(f"const String kFirmwareContractJson = r'''{contract_text}''';")
    lines.append("")
    lines.append("/// manifest.json schema 版本。")
    lines.append(f"const int kFirmwareManifestSchema = {contract['schema']};")
    lines.append("")
    lines.append("/// 固件发布项目标识。")
    lines.append(f"const String kFirmwareReleaseProject = '{contract['project']}';")
    lines.append("")
    lines.append("/// GitHub Release 固件 zip 前缀。")
    lines.append(f"const String kFirmwareZipPrefix = '{contract['zip_prefix']}';")
    lines.append("")
    lines.append("/// zip 内固件镜像文件名。")
    lines.append(f"const String kFirmwareImageName = '{contract['firmware_filename']}';")
    lines.append("")
    lines.append("/// zip 内引导程序文件名。")
    lines.append(f"const String kFirmwareBootloaderName = '{contract['bootloader_filename']}';")
    lines.append("")
    lines.append("/// zip 内分区表文件名。")
    lines.append(f"const String kFirmwarePartitionTableName = '{contract['partition_table_filename']}';")
    lines.append("")
    lines.append("/// zip 内清单文件名。")
    lines.append(f"const String kFirmwareManifestName = '{contract['manifest_filename']}';")
    lines.append("")
    lines.append("/// Release 校验和文件名。")
    lines.append(f"const String kSha256SumsAssetName = '{contract['sha256sums_filename']}';")
    lines.append("")
    lines.append("/// zip 内清单签名文件名（原始 64 字节 Ed25519 签名）。")
    lines.append(f"const String kFirmwareSignatureName = '{contract['signature_filename']}';")
    lines.append("")
    lines.append("/// 清单签名算法。")
    lines.append(f"const String kFirmwareSignatureAlgorithm = '{contract['signature_algorithm']}';")
    lines.append("")
    lines.append("/// 签名密钥 ID（SHA-256(raw public key) 前 16 位十六进制）。")
    lines.append(f"const String kFirmwareSigningKeyId = '{contract['signing_key_id']}';")
    lines.append("")
    lines.append("/// APP 内置验签公钥（32 字节 Ed25519 原始公钥的十六进制）。")
    lines.append(f"const String kFirmwareSigningPublicKeyHex = '{contract['signing_public_key_hex']}';")
    lines.append("")
    lines.append("/// 支持的板型（manifest.board / zip 后缀）。")
    lines.append(f"const List<String> kFirmwareBoards = <String>[{', '.join(repr(b).replace(chr(34), chr(39)) for b in boards)}];")
    lines.append("")
    lines.append("/// 板型到 PlatformIO 环境的映射。")
    lines.append("const Map<String, String> kFirmwareBoardEnvs = <String, String>{")
    for board in boards:
        lines.append(f"  '{board}': '{board_envs[board]}',")
    lines.append("};")
    lines.append("")
    lines.append("/// 板型到 ESP32 镜像头芯片 ID 的映射。")
    lines.append("const Map<String, int> kFirmwareBoardChipIds = <String, int>{")
    for board in boards:
        lines.append(f"  '{board}': {chip_ids[board]},")
    lines.append("};")
    lines.append("")
    lines.append("/// 引导程序写入偏移（0x0）。")
    lines.append(f"const int kFirmwareBootloaderOffset = {dart_hex(contract['bootloader_offset'])};")
    lines.append("")
    lines.append("/// 引导程序最大长度（0x8000）。")
    lines.append(f"const int kFirmwareBootloaderMaxSize = {dart_hex(contract['bootloader_max_size'])};")
    lines.append("")
    lines.append("/// 分区表写入偏移（0x8000）。")
    lines.append(f"const int kFirmwarePartitionTableOffset = {dart_hex(contract['partition_table_offset'])};")
    lines.append("")
    lines.append("/// 分区表最大长度（0x1000）。")
    lines.append(f"const int kFirmwarePartitionTableMaxSize = {dart_hex(contract['partition_table_max_size'])};")
    lines.append("")
    lines.append("/// otadata 分区偏移（0xE000）。")
    lines.append(f"const int kFirmwareOtaDataOffset = {dart_hex(contract['otadata_offset'])};")
    lines.append("")
    lines.append("/// otadata 分区长度（0x2000）。")
    lines.append(f"const int kFirmwareOtaDataSize = {dart_hex(contract['otadata_size'])};")
    lines.append("")
    lines.append("/// app 分区写入偏移（0x10000）。")
    lines.append(f"const int kFirmwareAppOffset = {dart_hex(contract['app_offset'])};")
    lines.append("")
    lines.append("/// app 分区容量（0x1E0000）。")
    lines.append(f"const int kFirmwareAppPartitionSize = {dart_hex(contract['app_partition_size'])};")
    lines.append("")
    lines.append("/// USB 刷写使用的 Flash 模式。")
    lines.append(f"const String kFirmwareFlashMode = '{contract['flash_mode']}';")
    lines.append("")
    lines.append("/// USB 刷写使用的 Flash 频率。")
    lines.append(f"const String kFirmwareFlashFreq = '{contract['flash_freq']}';")
    lines.append("")
    lines.append("/// USB 刷写使用的 Flash 容量。")
    lines.append(f"const String kFirmwareFlashSize = '{contract['flash_size']}';")
    lines.append("")
    return "\n".join(lines)


def main() -> None:
    repo_root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description="同步固件发布契约常量到 APP")
    parser.add_argument(
        "--contract",
        type=Path,
        default=repo_root.parent / "car-assistant-firmware" / "release_contract.json",
        help="固件仓 release_contract.json 路径",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=repo_root / "lib" / "core" / "ota" / "firmware_contract.g.dart",
        help="生成文件路径",
    )
    args = parser.parse_args()
    contract_text = args.contract.read_text(encoding="utf-8")
    contract = json.loads(contract_text)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(render(contract_text, contract), encoding="utf-8")
    print(f"[sync_firmware_contract] wrote {args.output}")


if __name__ == "__main__":
    main()
