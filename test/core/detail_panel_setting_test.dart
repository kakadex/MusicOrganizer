import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:musicorganizer/core/settings/settings_backup.dart';

/// 详情栏三态的**设置键契约**测试（2026-12-11 新增）。
///
/// ## 这条测试守的是什么
///
/// 「视图 → 详情栏」用**字符串三态**（`auto` / `show` / `hide`）而不是布尔，
/// 原因是布尔分不出「用户主动关了」和「从没管过」——宽窗口下用户点一下
/// 想关掉，存进去的 `false` 与默认值无法区分，结果关不掉。
///
/// 这条测试把三态的**备份契约**钉死：
/// 1. `detail_panel` 必须被识别为「可备份的字符串设置」（否则导出设置会漏它）；
/// 2. 默认值必须是 `auto`（否则「恢复默认设置」会把它重置成错误语义）；
/// 3. 导入时认不出的值必须回落到 `auto`，不能保留脏值。
///
/// ## 抗假绿
///
/// 把 `keyDetailPanel` 从 `kindOf` 的 stringKey 分支删掉 → 第 1 条红；
/// 把默认值改成 `'hide'` → 第 2 条红；
/// 把校验分支删掉 → 第 3 条红。
void main() {
  test('detail_panel 被识别为可备份的字符串设置', () {
    expect(SettingsBackup.kindOf('detail_panel'), SettingsKind.stringKey,
        reason: '不识别的话「导出设置」不会带上它，用户换机器后详情栏状态丢失');
  });

  test('detail_panel 默认值是 auto', () {
    expect(SettingsBackup.defaults()['detail_panel'], 'auto',
        reason: '默认必须是 auto（按窗口宽度自动判断），不能是 show/hide');
  });

  test('导入认不出的值 → 回落 auto（不保留脏值）', () {
    for (final String dirty in <String>['yes', '真', 'SHOW', '1', '']) {
      final SettingsImport r = SettingsBackup.fromJson(
        '{"app":"MusicOrganizer","version":1,'
        '"settings":{"detail_panel":"$dirty"}}',
      );
      expect(r.ok, isTrue, reason: '备份整体应能导入（只是这个键被修正）');
      final Object? v = r.values['detail_panel'];
      // 空串会被当成"没给值"直接跳过，其余脏值应被改成 auto
      if (dirty.isNotEmpty) {
        expect(v, 'auto', reason: '脏值「$dirty」应被改成 auto');
        expect(r.warnings.any((String w) => w.contains('detail_panel')), isTrue,
            reason: '修正必须留痕，否则用户不知道自己的设置被改了');
      }
    }
  });

  test('合法三态值原样保留，不被误改', () {
    for (final String good in <String>['auto', 'show', 'hide']) {
      final SettingsImport r = SettingsBackup.fromJson(
        '{"app":"MusicOrganizer","version":1,'
        '"settings":{"detail_panel":"$good"}}',
      );
      expect(r.ok, isTrue);
      expect(r.values['detail_panel'], good,
          reason: '合法值「$good」不该被改动');
    }
  });

  test('导出会带上 detail_panel（白名单与 kindOf 一致）', () {
    // buildExport 只导出 kindOf 认识的键；这里验证它确实在名单里，
    // 防止「默认值加了、白名单忘了」这类只改一半的情况。
    final String json = SettingsBackup.toJson(
      <String, Object?>{'detail_panel': 'hide', 'mode': 'x'},
      null,
    );
    expect(json.contains('detail_panel'), isTrue,
        reason: '导出必须包含 detail_panel');
    expect(json.contains('"mode"'), isFalse,
        reason: '不认识的键不该被导出');
  });

  test('启动加载白名单包含 detail_panel（否则「写了读不回来」）', () async {
    // ## 这条测试守的是一个**实测踩到的真 bug**
    //
    // `Repo._loadSettings()` 用一份固定白名单把 SharedPreferences 的键捞进内存。
    // `setSetting('detail_panel', 'hide')` 能写进磁盘，但白名单里没有它，
    // 启动后内存里读不到 → 界面回落到 fallback='auto' → **用户关掉详情栏，
    // 重启又冒出来**。
    //
    // 这类 bug 单元测试很难覆盖（要起真 SharedPreferences），所以改成
    // **源码级断言**：直接读 repo.dart 的源码文本，确认白名单里列了这个键。
    // 比起「记得加」，这是能失败的可执行检查。
    final File f = File('lib/app/repo.dart');
    expect(f.existsSync(), isTrue, reason: '找不到 repo.dart，测试路径不对');
    final String src = f.readAsStringSync();
    // 定位 _loadSettings 里那段白名单：
    // 起点 = 方法签名，终点 = 下一个方法的签名（`migrateThemeMode`）。
    // **不用 `}) {` 当边界**：那个串在方法体里根本不出现，indexOf 会返回 -1
    // ——第一版就是这么写的，测试自己先失败了（并且正确报出「找不到」）。
    final int start = src.indexOf('Future<void> _loadSettings()');
    expect(start, greaterThan(0),
        reason: '找不到 _loadSettings 方法——方法改名了就同步改这条测试');
    final int next = src.indexOf('Future<void> migrateThemeMode()', start);
    expect(next, greaterThan(start),
        reason: '找不到下一个方法作为边界——结构调整了就同步改这条测试');
    final String block = src.substring(start, next);
    expect(block.contains("'detail_panel'"), isTrue,
        reason: '启动加载白名单缺 detail_panel —— 会导致「关掉详情栏，重启又出现」');
  });
}
