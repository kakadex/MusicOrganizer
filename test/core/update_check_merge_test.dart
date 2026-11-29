import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/update/app_update.dart';
import 'package:musicorganizer/core/update/update_check.dart';

/// 双站合成逻辑测试：直接调用生产的 [mergeOutcomes]，不再复刻判定。
/// 2026-11-27 审查 T-21：复刻副本曾漏掉「所有来源都没拿到版本信息」
/// 分支仍全绿；现在改坏生产函数，这里立刻变红。
void main() {
  Release rel(String version, String source) => Release(
        tag: 'v$version',
        version: version,
        apkUrl: 'https://example.com/x.apk',
      );

  group('双站合成', () {
    test('两侧都有版本：取版本号更高的（GitHub 更新时赢）', () {
      final UpdateOutcome out = mergeOutcomes(
        UpdateOutcome(
            release: rel('0.3.2', 'Gitee 版本清单'),
            source: 'Gitee 版本清单',
            failures: const <String>[]),
        UpdateOutcome(
            release: rel('0.3.3', 'GitHub 版本清单'),
            source: 'GitHub 版本清单',
            failures: const <String>[]),
      );
      expect(out.release!.version, '0.3.3');
      expect(out.source, 'GitHub 版本清单');
      expect(out.failures, isEmpty);
    });

    test('Gitee 更新时赢（反向也成立）', () {
      final UpdateOutcome out = mergeOutcomes(
        UpdateOutcome(
            release: rel('0.4.0', 'Gitee 版本清单'),
            source: 'Gitee 版本清单',
            failures: const <String>[]),
        UpdateOutcome(
            release: rel('0.3.9', 'GitHub Release 接口'),
            source: 'GitHub Release 接口',
            failures: const <String>[]),
      );
      expect(out.release!.version, '0.4.0');
      expect(out.source, 'Gitee 版本清单');
    });

    test('版本相同：取先完成的一侧（Gitee）', () {
      final UpdateOutcome out = mergeOutcomes(
        UpdateOutcome(
            release: rel('0.3.3', 'Gitee 版本清单'),
            source: 'Gitee 版本清单',
            failures: const <String>[]),
        UpdateOutcome(
            release: rel('0.3.3', 'GitHub 版本清单'),
            source: 'GitHub 版本清单',
            failures: const <String>[]),
      );
      expect(out.release!.version, '0.3.3');
      expect(out.source, 'Gitee 版本清单');
    });

    test('一侧失败：另一侧直接用，失败原因保留', () {
      final UpdateOutcome out = mergeOutcomes(
        UpdateOutcome(
            release: null, source: '', failures: <String>['Gitee 清单：超时']),
        UpdateOutcome(
            release: rel('0.3.3', 'GitHub 版本清单'),
            source: 'GitHub 版本清单',
            failures: const <String>[]),
      );
      expect(out.release!.version, '0.3.3');
      expect(out.failures, <String>['Gitee 清单：超时']);
    });

    test('都失败：release 为 null，原因合并', () {
      final UpdateOutcome out = mergeOutcomes(
        UpdateOutcome(
            release: null, source: '', failures: <String>['Gitee 清单：超时']),
        UpdateOutcome(
            release: null,
            source: '',
            failures: <String>['GitHub 清单：超时']),
      );
      expect(out.release, isNull);
      // 两条来源失败 + 生产函数补的「所有来源都没拿到版本信息」。
      expect(out.failures.length, 3);
      expect(out.failures, contains('所有来源都没拿到版本信息'));
    });

    test('高版本一侧带失败原因：来源里注明（漏推一侧可见）', () {
      final UpdateOutcome out = mergeOutcomes(
        UpdateOutcome(
            release: rel('0.3.2', 'Gitee 版本清单'),
            source: 'Gitee 版本清单',
            failures: const <String>[]),
        UpdateOutcome(
            release: rel('0.3.3', 'GitHub Release 接口'),
            source: 'GitHub Release 接口',
            failures: <String>['GitHub 清单：不是有效清单']),
      );
      expect(out.release!.version, '0.3.3');
      expect(out.source, contains('GitHub'));
      expect(out.source, contains('不是有效清单'));
    });
  });
}

