import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 架构约束：**业务代码不许直接开底部抽屉**。
///
/// 为什么这条要用测试守住：桌面端要把「底部抽屉」换成「居中对话框」，靠的是
/// [showMoModal] 里唯一一处平台分叉。只要有人在业务代码里手写一次
/// `showModalBottomSheet`，那个面板在桌面上就会永远退回手机抽屉的样子 ——
/// 而这种破绽在 20 多个文件里靠人眼 review 是看不出来的。
///
/// 这条测试直接扫源码文本，比断言某个函数被调用更贴近真实约束：
/// 它不需要跑起整个 App，也不会因为重构内部实现而失效。
void main() {
  test('lib 下只有 ui_kit.dart 允许直接调用 showModalBottomSheet', () {
    final Directory lib = Directory('lib');
    expect(lib.existsSync(), isTrue, reason: '测试必须从仓库根目录运行');

    final List<String> offenders = <String>[];
    for (final FileSystemEntity e in lib.listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final String rel = e.path.replaceAll(r'\', '/');
      if (rel == 'lib/app/ui_kit.dart') continue;

      final List<String> lines = e.readAsLinesSync();
      for (int i = 0; i < lines.length; i++) {
        final String line = lines[i];
        // 只看真实调用：调用点必然带 <T>( 或 (
        final bool calls = RegExp(r'showModalBottomSheet\s*(<[^>]*>)?\s*\(')
            .hasMatch(line);
        if (!calls) continue;
        // 注释里提到名字不算违规
        if (line.trimLeft().startsWith('//')) continue;
        offenders.add('$rel:${i + 1}  ${line.trim()}');
      }
    }

    expect(offenders, isEmpty,
        reason: '以下位置绕过了桌面/手机的平台分叉，改为调用 showMoModal：\n'
            '${offenders.join('\n')}');
  });

  test('lib 下所有 showMoSheet/showMoModal 调用点都在 ui_kit 之外（即真的有人用）',
      () {
    final Directory lib = Directory('lib');
    int count = 0;
    for (final FileSystemEntity e in lib.listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final String rel = e.path.replaceAll(r'\', '/');
      if (rel == 'lib/app/ui_kit.dart') continue;
      for (final String line in e.readAsLinesSync()) {
        if (line.trimLeft().startsWith('//')) continue;
        if (RegExp(r'\bshowMoSheet\s*<|\bshowMoModal\s*<|\bshowMoDialog\s*<')
            .hasMatch(line)) {
          count++;
        }
      }
    }
    // 22 处 showMoSheet + 8 处收敛点。数字跌到很低说明有人把面板删了
    expect(count, greaterThanOrEqualTo(25),
        reason: '全仓面板调用点只剩 $count 处，检查是否误删');
  });
}
