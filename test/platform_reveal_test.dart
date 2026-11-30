// 探针：验证 Flutter -> 原生 revealInExplorer 通道真的接通。
// 直接调 MethodChannel，绕过界面（本机截图抓不到 Flutter GPU 表面）。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/platform/reveal_in_explorer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("revealInExplorer：通道名为 appearance，方法名与原生侧一致", () async {
    final List<MethodCall> calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("com.dsh.musicorganizer/appearance"),
      (MethodCall call) async {
        calls.add(call);
        return true;
      },
    );
    final bool ok = await RevealInExplorer.reveal(r"C:\tmp\a.mp3");
    expect(ok, isTrue);
    expect(calls.length, 1);
    expect(calls.first.method, "revealInExplorer");
    final Map<Object?, Object?> args = calls.first.arguments as Map<Object?, Object?>;
    expect(args["path"], r"C:\tmp\a.mp3");
    // ignore: avoid_print
    print("PROBE method=${calls.first.method} args=${calls.first.arguments}");
  });

  test("revealInExplorer：原生返回 false 时桥返回 false（不静默成功）", () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("com.dsh.musicorganizer/appearance"),
      (MethodCall call) async => false,
    );
    expect(await RevealInExplorer.reveal(r"C:\tmp\a.mp3"), isFalse);
  });

  test("revealInExplorer：空路径不调用原生", () async {
    int n = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("com.dsh.musicorganizer/appearance"),
      (MethodCall call) async { n++; return true; },
    );
    expect(await RevealInExplorer.reveal(""), isFalse);
    expect(n, 0, reason: "空路径应在 Dart 侧就挡掉，不该打到原生");
  });

  test("revealInExplorer：原生抛异常时返回 false（不崩）", () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel("com.dsh.musicorganizer/appearance"),
      (MethodCall call) async => throw PlatformException(code: "boom"),
    );
    expect(await RevealInExplorer.reveal(r"C:\tmp\a.mp3"), isFalse);
  });
}
