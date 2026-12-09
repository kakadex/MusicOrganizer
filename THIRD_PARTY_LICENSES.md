# 第三方组件与许可证声明

本文件列出 MusicOrganizer 使用的第三方开源组件及其许可证。
分发本软件时请随附本文件与各组件许可证全文。

---

## 声学指纹相关（2026-12-09 新增）

### ffmpeg_kit_flutter_new_audio 3.0.0

| 项 | 内容 |
|---|---|
| 用途 | 把音频解码成 PCM（供指纹计算） |
| 许可证 | **LGPL-3.0** |
| 来源 | https://github.com/sk3llo/ffmpeg_kit_flutter |
| 内含 | FFmpeg 8.1.3 + FFprobe，audio 变体（lame / libvorbis / opus / speex 等） |

**LGPL-3.0 义务说明（本项目如何履行）**：

- 本项目**不修改** `ffmpeg_kit_flutter_new_audio` 的源码，仅以依赖形式使用；
- 使用**预编译原生库**（构建时不编译 C），未对 FFmpeg 做任何修改；
- 因此本项目自身代码不受 LGPL 传染，可闭源分发；
- **分发义务**：随包附上本文件与该组件及其内含库的许可证全文。
  Windows 端的预编译包自带的许可证声明会由插件安装到
  `licenses/ffmpeg_kit_flutter_new_audio/`（exe 同级目录），**需随安装包一起分发**。

### chromaprint_dart 1.0.0+1

| 项 | 内容 |
|---|---|
| 用途 | Chromaprint 音频指纹算法的纯 Dart 移植；用于「深度核验」判断两个文件是否同一录音 |
| 许可证 | **LGPL-2.1**（GNU Lesser General Public License v2.1） |
| 来源 | https://github.com/hanskokx/chromaprint_dart |
| 上游算法 | Chromaprint（https://github.com/acoustid/chromaprint） |

**LGPL-2.1 义务说明（本项目如何履行）**：

- 本项目**不修改** `chromaprint_dart` 的源码，仅以依赖形式（未修改的 pub 包）使用；
- 因此本项目自身代码不受 LGPL 传染，可闭源分发；
- 本项目**不静态修改、不重编译**该库；若用户需要替换该库版本，可直接在
  `pubspec.yaml` 中指定其他版本，无需修改本项目代码（满足「可替换」要求）；
- **分发义务**：随包附上本文件与 LGPL-2.1 许可证全文。

---

## 关于「深度核验」功能的说明

该功能**默认关闭**，只在用户于「整理 → 重复文件筛选」结果弹窗中主动点击
「深度核验」按钮时才运行。它会把待比对的文件解码为 PCM 并计算指纹，
**全程在本机完成，不联网、不上传任何音频数据**。

实测耗时约 **0.5~2 秒/首**（解码 + 指纹），因此只对「疑似重复且字节不同」的
少量文件运行，不会扫描全库。

---

## 构建与分发注意

### 首次构建需要联网

`ffmpeg_kit_flutter_new_audio` 在**首次构建时会从 GitHub 下载预编译原生库**
（Windows x86_64 约 12.19 MB）。这是插件的设计，不是本项目的选择。

- 离线环境构建会失败，需先联网完成一次构建；
- 若网络无法访问 GitHub，可按插件 README 设置 `FFMPEGKIT_LOCAL_DIR`
  指向本地库目录，或用镜像（参见插件文档的 `FFMPEG_KIT_*_URL` 环境变量）。

### 包体积

| 平台 | 增量 |
|---|---|
| Windows | **+25~35 MB**（解压后） |
| Android | **+10~20 MB** 每 ABI |

---

## 许可证全文

各组件许可证全文见 `licenses/` 目录（若未随包提供，可从上述来源地址获取）。

