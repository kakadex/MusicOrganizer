import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/log/log.dart';

/// 日志异步写盘（0.2.65）：info 入队、error 立即落盘、flush 保证读到最新。
void main() {
  late Directory base;

  setUp(() async {
    Log.resetForTest();
    base = await Directory.systemTemp.createTemp('mo_log_');
    Log.dirOverride = () async => base;
  });

  tearDown(() async {
    Log.resetForTest();
    try {
      await base.delete(recursive: true);
    } catch (_) {
      // 忽略
    }
  });

  Future<File> logFile() async {
    await Log.init();
    return File('${base.path}/logs/app.log');
  }

  Future<String> readAll() async {
    final File f = await logFile();
    if (!f.existsSync()) return '';
    return f.readAsStringSync();
  }

  test('info 入队后不会立即落盘，flush 后落盘', () async {
    await Log.init();
    Log.info('第一行');
    Log.info('第二行');

    // 还没 flush：文件不存在（info 只在攒满 32 条或定时器触发时才写）
    final File f = await logFile();
    expect(f.existsSync(), isFalse, reason: 'info 不应立即写盘');

    await Log.flush();
    final String text = await readAll();
    expect(text, contains('第一行'));
    expect(text, contains('第二行'));
  });

  test('error 立即落盘，不用等 flush', () async {
    await Log.init();
    Log.error('出错了');

    final String text = await readAll();
    expect(text, contains('出错了'));
    expect(text, contains('[E]'), reason: '错误日志带 E 标记');
  });

  test('错误堆栈保留函数名，不只剩 #0/#1', () async {
    await Log.init();
    Log.error(
      'boom',
      stack: StackTrace.fromString(
        '#0      Foo.build (package:a/b.dart:1:2)\n'
        '#1      main (package:a/main.dart:3:4)',
      ),
    );

    final String text = await readAll();
    expect(text, contains('Foo.build'), reason: '函数名不能丢');
    expect(text, contains('main'), reason: '第二帧函数名不能丢');
  });

  test('含空格的函数名要完整保留（中-6 回归）', () async {
    // 旧实现剥掉 #N 之后还有一次 indexOf(' ') 截断，把这类帧切坏：
    //   "Foo.build.<anonymous closure>" -> "Foo.build.<anonymous"
    //   "<asynchronous suspension>"     -> "<asynchronous"
    // 排障时认不出真实帧。
    await Log.init();
    Log.error(
      'boom2',
      stack: StackTrace.fromString(
        '#0      Foo.build.<anonymous closure> (package:a/b.dart:1:2)\n'
        '#1      <asynchronous suspension>\n'
        '#2      _RootZone.runUnary (dart:async/zone.dart:1618:9)',
      ),
    );

    final String text = await readAll();
    expect(text, contains('Foo.build.<anonymous closure>'),
        reason: '闭包后缀不能被截掉');
    expect(text, contains('<asynchronous suspension>'),
        reason: '异步帧标记不能被截断');
    expect(text, contains('_RootZone.runUnary'),
        reason: '带下划线的普通函数名要完整');
    expect(text, isNot(contains('Foo.build.<anonymous /')),
        reason: '不应出现被截断的形态');
  });

  test('readTail 会先把队列写进去再读', () async {
    await Log.init();
    Log.info('还没写盘的一行');
    final String tail = await Log.readTail();
    expect(tail, contains('还没写盘的一行'));
  });

  test('clear 清空后文件为空', () async {
    await Log.init();
    Log.error('要清掉的一行');
    expect(await readAll(), contains('要清掉的一行'));

    await Log.clear();
    expect(await readAll(), '');
  });

  test('批量写：32 条 info 触发一次落盘', () async {
    await Log.init();
    for (int i = 0; i < 32; i++) {
      Log.info('批量第 $i 行');
    }
    // 第 32 条触发异步 flush，等一下让它写完
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final String text = await readAll();
    expect(text, contains('批量第 31 行'));
  });
}
