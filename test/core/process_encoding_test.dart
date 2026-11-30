/// 子进程输出的编码回归测试。
///
/// **治的是 2026-11-30 用户实测崩溃**：
/// 曲库里混进了目录（如 `周华健,齐豫/周华健`），双击「播放」→
/// `cmd /c start` 找不到文件 → Windows 往 stderr 写**中文**错误（GBK 编码）→
/// Dart 按 UTF-8 解码 → 抛 `FormatException: Missing extension byte`。
/// 该异常发生在流式解码的 socket 回调里，**不归 await 管**，
/// 直达全局错误处理 → 弹崩溃页 → 用户点「确定」后退出。
///
/// 这批测试**必须跑真实子进程**：用 `debugRun` 之类的替身会绕过编码层，
/// 编码写错也照样通过（那就是假绿）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('子进程编码', () {
    // ─────────────────────────────────────────────────────────────────
    // 最底层、最不会骗人的一条：直接对 GBK 字节做两种解码。
    //
    // 这条不依赖任何外部命令、不依赖本机代码页，任何机器上结论都一样。
    // 它证明的是「机制」：GBK 字节按 UTF-8 解必抛，按 latin1 解必成功。
    // ─────────────────────────────────────────────────────────────────
    test('机制：GBK 字节按 utf8 解必抛、按 latin1 解必成功', () {
      // 「中文」两个字的 GBK 编码
      final List<int> gbk = <int>[0xD6, 0xD0, 0xCE, 0xC4];

      expect(
        () => utf8.decode(gbk),
        throwsA(isA<FormatException>()),
        reason: 'GBK 字节按 UTF-8 解必须抛——这就是崩溃的机制',
      );
      expect(() => latin1.decode(gbk), returnsNormally,
          reason: 'latin1 对任意字节都成功，这是我们选它的理由');
      expect(latin1.decode(gbk), hasLength(4), reason: 'latin1 逐字节还原，长度不变');
    });

    // ─────────────────────────────────────────────────────────────────
    // 用一条**会立刻退出**的真实命令产生中文输出。
    //
    // 不能用 `cmd /c start`：它找不到文件时会弹系统对话框并**挂住**，
    // 测试会卡到超时（实测 30 秒超时）。`cmd /c dir` 指一个不存在的
    // 中文路径则立即返回、并把中文错误写进 stderr，更适合做编码探针。
    // ─────────────────────────────────────────────────────────────────
    test('真实 cmd：中文错误输出，latin1 不抛异常', () async {
      if (!Platform.isWindows) {
        markTestSkipped('仅 Windows 有 cmd.exe');
        return;
      }
      // dir 一个不存在的中文目录：立即返回、stderr 写中文
      const String bogus = r'D:\不存在的目录_编码测试';
      final ProcessResult r = await Process.run(
        'cmd',
        <String>['/c', 'dir', bogus],
        stdoutEncoding: latin1,
        stderrEncoding: latin1,
        runInShell: false,
      );
      expect(r.exitCode, isNot(0), reason: '目录不存在，dir 必然非 0');
      expect(r.stderr, isA<String>());
      expect('${r.stderr}'.trim(), isNotEmpty,
          reason: '有错误输出才证明覆盖了「中文写进 stderr」这条路径');
    });

    // ─────────────────────────────────────────────────────────────────
    // 反证：同一命令、同样的中文目标，指明 utf8 时必须抛。
    //
    // 这条是上一条的对照组。没有它，上一条只能证明「跑通了」，
    // 不能证明「是 latin1 救了它」——万一这台机器的 cmd 恰好不输出中文，
    // 上一条在 utf8 下也会通过，就失去了分辨力。
    // ─────────────────────────────────────────────────────────────────
    test('反证：同一命令指明 utf8 时必须抛 FormatException', () async {
      if (!Platform.isWindows) {
        markTestSkipped('仅 Windows 有 cmd.exe');
        return;
      }
      const String bogus = r'D:\不存在的目录_编码测试';
      Object? caught;
      StackTrace? st;
      try {
        await Process.run(
          'cmd',
          <String>['/c', 'dir', bogus],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
          runInShell: false,
        );
      } catch (e, s) {
        caught = e;
        st = s;
      }
      expect(caught, isNotNull,
          reason: 'utf8 解 GBK 中文 stderr 必须抛异常；'
              '若这里为 null，说明本机 cmd 没输出中文，'
              '则该用例在本机无分辨力，需换一种触发方式');
      expect(caught, isA<FormatException>(),
          reason: '异常类型必须是 FormatException，实际是 $caught');
      expect('$caught', contains('Missing extension byte'),
          reason: '与用户报错逐字一致才说明复现了同一个缺陷');
      // 栈顶必须是流式解码，这正是「不归 await 管」的原因
      expect('$st', contains('_Utf8Decoder'),
          reason: '栈里应出现 _Utf8Decoder，证明走的是系统编码解码层');
    });
  });
}
