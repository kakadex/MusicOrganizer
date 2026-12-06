#!/usr/bin/env python3
"""生成 CI 用的极小测试音频样本（几十字节，不是真实音乐）。

## 为什么要这个脚本

`integration_test/cold_start_test.dart` 与 `real_library_test.dart` 需要一个
**真实存在的音频目录**才能跑（它们走 `DesktopFileStore`，用 dart:io 直接读盘）。
真实曲库动辄几十 MB，不该进仓库；而这两个测试验的是
「扫描 → 落盘 → 缓存恢复」这条链路，**不关心音频内容是否好听**。

所以 CI 里用本脚本现生成几个最小的合法文件即可。

## 生成的是什么

- `.mp3`：`ID3v2.3` 空标签头（10 字节）+ 若干 MPEG-1 Layer III 帧头
- `.flac`：`fLaC` 魔数 + STREAMINFO 块（34 字节，全 0 参数）
- `.m4a`：`ftyp` + 空的 `moov`

这些不是可播放的完整音频，但**文件头与扩展名都是合法的**，足以让
`VFile.audio()` 认出来、让扫描器把它们当音频文件处理 —— 这正是测试要的。

## 用法

    python tools/gen_test_audio.py <输出目录>

退出码 0 = 成功。
"""

import os
import struct
import sys

# Windows 上 Python 的 stdout 默认用本地代码页（英文系统是 cp1252），
# 打印中文会直接抛 UnicodeEncodeError 把脚本打挂。
# 2026-12-06 实测：GitHub Actions 的 windows-latest 就是这样，
# `python tools/gen_test_audio.py` 报
# `UnicodeEncodeError: 'charmap' codec can't encode characters`。
# 本地能跑是因为终端代码页是 GBK/UTF-8，属于「环境差异」而非代码问题。
#
# 这里把标准输出重设为 UTF-8（errors="replace" 兜底，绝不因为打印失败而中断）。
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")


def make_mp3(path: str) -> None:
    """最小 MP3：ID3v2.3 空标签 + 两个 MPEG-1 Layer III 帧头（不含真实音频数据）。"""
    id3_header = b"ID3\x03\x00\x00\x00\x00\x00\x00"
    # 0xFF 0xFB = MPEG-1 Layer III, 无 CRC；0x90 = 128kbps 44.1kHz
    frame_header = bytes([0xFF, 0xFB, 0x90, 0x64])
    frame = frame_header + b"\x00" * 413  # 128kbps@44.1kHz 一帧约 417 字节
    with open(path, "wb") as f:
        f.write(id3_header + frame * 2)


def make_flac(path: str) -> None:
    """最小 FLAC：'fLaC' 魔数 + STREAMINFO 块头 + 34 字节全零参数。"""
    magic = b"fLaC"
    # 块头：最后一块(0x80) | 类型 0 (STREAMINFO) | 长度 34
    block_header = bytes([0x80, 0x00, 0x00, 34])
    streaminfo = b"\x00" * 34
    with open(path, "wb") as f:
        f.write(magic + block_header + streaminfo)


def make_m4a(path: str) -> None:
    """最小 M4A：'ftyp' box + 空 'moov' box。"""
    ftyp_payload = b"M4A " + struct.pack(">I", 0) + b"M4A mp42isom"
    ftyp = struct.pack(">I", len(ftyp_payload) + 8) + b"ftyp" + ftyp_payload
    moov = struct.pack(">I", 8) + b"moov"
    with open(path, "wb") as f:
        f.write(ftyp + moov)


def main() -> int:
    if len(sys.argv) != 2:
        print("用法: python tools/gen_test_audio.py <输出目录>", file=sys.stderr)
        return 2

    out_dir = sys.argv[1]
    os.makedirs(out_dir, exist_ok=True)

    makers = {
        "sample-01.mp3": make_mp3,
        "sample-02.mp3": make_mp3,
        "sample-03.flac": make_flac,
        "sample-04.m4a": make_m4a,
    }

    total = 0
    for name, maker in makers.items():
        path = os.path.join(out_dir, name)
        maker(path)
        size = os.path.getsize(path)
        total += size
        print(f"  生成 {name}  ({size} 字节)")

    print(f"完成：{len(makers)} 个文件，共 {total} 字节 → {out_dir}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
