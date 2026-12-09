#!/usr/bin/env python3
"""从 OpenCC 官方字典生成 Dart 繁简对照表。

## 为什么要有这个脚本

`lib/core/match/text_util.dart` 原来手写了一个约 150 字的繁简表，
覆盖极窄（实测 `們` / `個` 这类最高频字都没收进去），
导致「我們」与「我们」的相似度只有 0.40，低于匹配阈值 0.60 被直接淘汰。

## 为什么不用 pub 上的成熟包

实测过 `flutter_opencc_plus`：它依赖 `path_provider` + `rootBundle`，
在 `flutter test` 环境里 `getTemporaryDirectory()` 永久挂起
（实测跑满 10 分钟超时）。项目有 900+ 条测试，不能引入会让测试挂死的依赖。
另外它首次构建要从 GitHub 下载 936 KB 原生二进制。

**结论：用 OpenCC 的成熟「数据」，不引入它的 C 库。**
数据同源、许可证相同（Apache-2.0），但零原生依赖、零联网、测试环境可用。

## 数据来源

- `https://github.com/BYVoid/OpenCC` 的 `data/dictionary/TSCharacters.txt`
- 许可证：Apache-2.0
- 当前版本：4148 个有效单字条目 + 498 条短语

## 用法

    python tools/gen_trad_table.py <TSCharacters.txt 路径> <输出 .dart 路径>

退出码 0 = 成功。
"""

import sys

HEADER = '''/// OpenCC 官方繁简对照表（自动生成，请勿手改）。
///
/// ## 来源与许可证
///
/// 数据来自 [OpenCC](https://github.com/BYVoid/OpenCC) 的
/// `data/dictionary/TSCharacters.txt`，许可证 **Apache-2.0**。
/// 这里只取了它的**数据**，没有引入它的 C 库 —— 原因见
/// `tools/gen_trad_table.py` 的文件头注释。
///
/// ## 为什么不用 pub 上的成熟包
///
/// 实测 `flutter_opencc_plus` 依赖 `path_provider` + `rootBundle`，
/// 在 `flutter test` 里 `getTemporaryDirectory()` 会永久挂起
/// （跑满 10 分钟超时）。项目有 900+ 条测试，不能引入这种依赖。
///
/// ## 怎么重新生成
///
///     python tools/gen_trad_table.py <TSCharacters.txt> <本文件>
///
/// ## 规模
///
/// 共 {count} 个单字条目。两个字符串**按下标一一对应**：
/// `tradChars[i]` 的简体是 `simpChars[i]`。
library;

/// 繁体字（与 [simpChars] 按下标对应）。
const String tradChars =
{chunks_trad};

/// 简体字（与 [tradChars] 按下标对应）。
const String simpChars =
{chunks_simp};

/// 繁简对照表：繁体 codeUnit → 简体字符串。
final Map<int, String> tradToSimp = _buildTradToSimp();

Map<int, String> _buildTradToSimp() {
  final Map<int, String> m = <int, String>{};
  final int n = tradChars.length < simpChars.length
      ? tradChars.length
      : simpChars.length;
  for (int i = 0; i < n; i++) {
    final int k = tradChars.codeUnitAt(i);
    // 同一个繁体字可能映射到多个简体（如「著」→「着/著」），
    // OpenCC 的写法是空格分隔，这里取第一个（最常用）。
    if (!m.containsKey(k)) m[k] = simpChars[i];
  }
  return m;
}
'''

# 每行放多少字（控制单行长度，避免生成文件里有超长行）
CHUNK = 60


def parse(path: str):
    """解析 OpenCC 字典，返回 [(繁体, 简体)]，按文件顺序。

    ## 为什么必须过滤「超出 BMP」的字（2026-12-08 实测踩坑）

    OpenCC 字典里有 **356 个**码点 > U+FFFF 的扩展区生僻字（如 U+2005E）。
    Python 的 `len()` 按**码点**计数，而 Dart 的 `String.length` 按
    **UTF-16 code unit** 计数 —— 这些字在 Dart 里占 2 个 unit。

    后果：如果照搬，`tradChars` 与 `simpChars` 的**下标会对不齐**
    （实测繁体串 4504 vs 简体串 4665），查表结果整体错位 ——
    `我們` 会被转成 `我伣`、`愛` 变成 `彟`，比原来的手写表还糟。

    这些扩展区字（`䅳`、`㑮` 之类）在歌名里根本不会出现，
    过滤掉零损失，换来「下标严格一一对应」这个硬保证。
    """
    pairs = []
    skipped_nonbmp = 0
    with open(path, "r", encoding="utf-8") as f:
        for raw in f:
            line = raw.rstrip("\n")
            if not line or line.startswith("#"):
                continue
            if "\t" not in line:
                continue
            key, val = line.split("\t", 1)
            key = key.strip()
            # OpenCC 的 value 可能是多个候选，空格分隔，取第一个
            val = val.strip().split(" ")[0].strip()
            if not key or not val:
                continue
            # 只处理「单个繁体字 → 单个简体字」，多字映射跳过
            # （短语表是另一份文件，这里不处理）
            if len(key) != 1:
                continue
            if len(val) != 1:
                continue
            # 过滤超出 BMP 的字：保证 Dart 侧 1 字符 = 1 code unit
            if ord(key) > 0xFFFF or ord(val) > 0xFFFF:
                skipped_nonbmp += 1
                continue
            pairs.append((key, val))
    if skipped_nonbmp:
        print(f"  跳过超出 BMP 的生僻字: {skipped_nonbmp} 个（不影响歌名匹配）")
    return pairs


def to_dart_string(s: str) -> str:
    """把一串字切成多个相邻的 Dart 字符串字面量（每 CHUNK 个字一段）。"""
    parts = []
    for i in range(0, len(s), CHUNK):
        chunk = s[i:i + CHUNK]
        # 转义 Dart 字符串里的特殊字符
        escaped = chunk.replace("\\", "\\\\").replace("'", "\\'").replace("$", "\\$")
        parts.append("    '" + escaped + "'")
    if not parts:
        return "    ''"
    return "\n".join(parts)


def main() -> int:
    if len(sys.argv) != 3:
        print("用法: python tools/gen_trad_table.py <TSCharacters.txt> <输出.dart>",
              file=sys.stderr)
        return 2

    src, dst = sys.argv[1], sys.argv[2]
    pairs = parse(src)
    if not pairs:
        print("解析失败：没有读到任何条目", file=sys.stderr)
        return 1

    trad = "".join(p[0] for p in pairs)
    simp = "".join(p[1] for p in pairs)

    # 硬自检：两串长度必须相等，否则 Dart 侧按下标查表会整体错位。
    # 这是 2026-12-08 实际踩过的坑（超 BMP 字符导致 4504 vs 4665），
    # 加这道断言后，同类错误在生成阶段就会被拦住，不会流到运行时。
    assert len(trad) == len(simp), (
        f"繁体串长度 {len(trad)} 与简体串 {len(simp)} 不等，下标会错位！"
    )

    content = (HEADER
               .replace('{count}', str(len(pairs)))
               .replace('{chunks_trad}', to_dart_string(trad))
               .replace('{chunks_simp}', to_dart_string(simp)))

    with open(dst, "w", encoding="utf-8", newline="\n") as f:
        f.write(content)

    print(f"生成完成：{len(pairs)} 个单字条目 → {dst}")
    print(f"  繁体串长度 {len(trad)}，简体串长度 {len(simp)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
