/// 仓库里的 `dist/latest.txt` 必须与当前版本一致 —— 防止「发版漏更清单」复发。
///
/// ## 为什么需要这条测试（2026-12-09 事故）
///
/// v0.3.28 发布后，`dist/latest.txt` **没有跟着更新**，仍是 0.3.27 的内容。
/// App 的「检查更新」读的就是这个文件（`endpoints.dart:110` 指向
/// `gitee.com/.../raw/main/dist/latest.txt`），于是用户装的是 0.3.28，
/// 点检查更新却显示「已是最新版本 0.3.27」，永远收不到升级提示。
///
/// 发版脚本 `publish_0_3_28.py` 的 `ASSETS` 里也没有 `latest.txt` —— 它是
/// **仓库文件**（走 raw/main 分支读取），不是 Release 附件，所以「附件传全了」
/// 并不能保证清单是对的。两个检查点都没覆盖到，才漏了两周。
///
/// 这条测试直接读仓库里的真实文件，与 `VERSION` 比对，漏更必红。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/update/app_update.dart';

const String _manifestUrl =
    'https://gitee.com/kakadex/MusicOrganizer/raw/main/dist/latest.txt';

void main() {
  group('dist/latest.txt 与当前版本一致', () {
    late String manifestText;
    late String versionFile;

    setUpAll(() {
      // 测试的工作目录是仓库根，直接读真实文件（不是构造的样例）。
      final File manifest = File('dist/latest.txt');
      expect(manifest.existsSync(), isTrue,
          reason: 'dist/latest.txt 不存在：App 的「检查更新」会读不到任何版本');
      manifestText = manifest.readAsStringSync();

      final File ver = File('VERSION');
      expect(ver.existsSync(), isTrue, reason: '仓库根缺少 VERSION 文件');
      versionFile = ver.readAsStringSync().trim();
    });

    test('清单能正常解析', () {
      final Release? r = AppUpdate.parseManifest(manifestText, _manifestUrl);
      expect(r, isNotNull, reason: '清单解析失败，App 会当作「没有更新信息」');
      expect(r!.version.isNotEmpty, isTrue);
    });

    test('清单 version 必须等于仓库 VERSION（漏更必红）', () {
      // 出测试包时会先升 VERSION 而故意不更清单（还没发版，更了等于让用户
      // 去下一个不存在的包）。这种情况用 RELEASE_PENDING.md 显式标出，
      // 本条标 **跳过**（输出 `~N`，可见），而不是静默通过。
      //
      // 为什么不用 if 直接 return：return 会让这条显示成「通过」，
      // 与真正校验通过混在一起 —— 那就是 2026-12-10 审查发现的假绿。
      if (File('RELEASE_PENDING.md').existsSync()) {
        markTestSkipped(
          '这是测试包（RELEASE_PENDING.md 存在），清单指向已发布的旧版本。'
          '正式发版更新 latest.txt 后请删掉 RELEASE_PENDING.md，本条会恢复真跑。',
        );
        return;
      }
      final Release? r = AppUpdate.parseManifest(manifestText, _manifestUrl);
      expect(r, isNotNull);
      expect(
        r!.version,
        versionFile,
        reason: 'dist/latest.txt 的 version=${r.version}，而 VERSION=$versionFile。'
            '发版时忘了更新清单 —— 用户会一直收不到新版本提示（2026-12-09 事故）。',
      );
    });

    test('清单 tag 必须指向对应版本', () {
      final Release? r = AppUpdate.parseManifest(manifestText, _manifestUrl);
      expect(r, isNotNull);
      expect(r!.tag, 'v${r.version}');
    });

    test('apk 与 zip 必须是绝对直链（不能是相对路径）', () {
      final Release? r = AppUpdate.parseManifest(manifestText, _manifestUrl);
      expect(r, isNotNull);
      // 写相对路径会让下载域名跟着「清单端点」走，一旦清单换镜像就会被
      // 下载白名单拒掉（见 app_update.dart:148 的说明与 2026-11-29 实测）。
      expect(r!.apkUrl.startsWith('https://'), isTrue,
          reason: 'apk 必须是 https 绝对地址，当前是：${r.apkUrl}');
      expect(r.zipUrl.startsWith('https://'), isTrue,
          reason: 'zip 必须是 https 绝对地址，当前是：${r.zipUrl}');
      // 直链里必须带上自己的版本号，避免指到旧包
      expect(r.apkUrl.contains(r.version), isTrue,
          reason: 'apk 直链里没有版本号 ${r.version}：${r.apkUrl}');
      expect(r.zipUrl.contains(r.version), isTrue,
          reason: 'zip 直链里没有版本号 ${r.version}：${r.zipUrl}');
    });

    test('size 与 sha256 必须齐全（否则 App 会弹「未校验」提示）', () {
      final Release? r = AppUpdate.parseManifest(manifestText, _manifestUrl);
      expect(r, isNotNull);
      expect(r!.apkSize > 0, isTrue, reason: 'size 缺失或为 0');
      expect(r.sha256.length, 64, reason: 'sha256 应为 64 位十六进制');
      expect(r.zipSize > 0, isTrue, reason: 'zip_size 缺失或为 0');
      expect(r.zipSha256.length, 64, reason: 'zip_sha256 应为 64 位十六进制');
    });

    test('清单里声明的字节数与 dist 里的实际文件一致', () {
      final Release? r = AppUpdate.parseManifest(manifestText, _manifestUrl);
      expect(r, isNotNull);

      // 安装包体积必须与真实文件一致：写错会让「下载完成后校验」直接判失败。
      // 历史事故：v0.3.24 曾把 zip_size 手填错 887 字节（见交接文档）。
      //
      // ## 为什么要显式 skip，而不是 if (exists) 包着断言
      //
      // 2026-12-10 审查发现：原来写成 `if (apk.existsSync()) { expect(...) }`，
      // 文件不存在时**整块断言被跳过、测试仍然绿**。而 `.gitignore` 是
      // `/dist/*` + `!dist/latest.txt`，所以 CI 干净检出时 `dist/` 里
      // 只有 latest.txt —— 这条断言在 CI 上**从未执行过一次**。
      //
      // 更糟的是两种绿的原因不同：本地绿是因为产物还在、CI 绿是因为跳过了。
      // 这叫结构性假绿：一条专门用来拦住「清单写错字节数」的测试，
      // 在最需要它的环境里始终空转。
      //
      // 现在改成：产物缺失时用 markTestSkipped 显式标出（flutter test 会打
      // 「~N: All tests skipped」，跳过数量是可见的），产物存在时才断言。
      // 这样「跳过」与「通过」在输出里能区分开，不会再混淆。
      final File apk = File('dist/${r!.apkName}');
      final File zip = File('dist/${r.zipName}');
      if (!apk.existsSync() || !zip.existsSync()) {
        markTestSkipped(
          'dist/ 里没有安装包产物（${r.apkName} / ${r.zipName}），'
          '本条无法校验字节数。发版前请先在本地跑一遍——'
          '这条断言只有在 dist/ 放了真实产物时才有意义。',
        );
        return;
      }

      expect(apk.lengthSync(), r.apkSize,
          reason: '清单 size=${r.apkSize}，而 ${r.apkName} 实际 '
              '${apk.lengthSync()} 字节');
      expect(zip.lengthSync(), r.zipSize,
          reason: '清单 zip_size=${r.zipSize}，而 ${r.zipName} 实际 '
              '${zip.lengthSync()} 字节');
    });
  });
}
