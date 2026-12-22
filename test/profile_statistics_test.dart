import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/profile/profile_statistics.dart';
import 'package:jnext/features/profile/settings_components.dart';
import 'package:material_ui/material_ui.dart';

import 'account_detail_layout_test.dart' show mountAccount, accountFields;

void main() {
  test('statistics preserves unknown facts and original input while splitting counters', () {
    const source = {
      '统计信息': '好友数 12 | 主题数 37 | 回帖数 284 | 未知指标 保留',
      '积分': '1623',
      '未知字段': '原值',
    };
    final result = ProfileStatistics.fromFields(source);
    expect(result.counts, {'好友数': '12', '主题数': '37', '回帖数': '284'});
    expect(result.fields, {'统计信息': '未知指标 保留', '积分': '1623', '未知字段': '原值'});
    expect(source['统计信息'], contains('|'));
  });
  test('traditional labels, grouped counts, zero and conflicting facts remain truthful', () {
    final result = ProfileStatistics.fromFields({
      '統計資訊': '主題數 1,234｜回帖數 3.5萬｜好友數 0',
      '主題數': '8',
      '其他': '未知',
    });
    expect(result.counts, {'主題數': '1,234', '回帖數': '3.5萬', '好友數': '0'});
    expect(result.fields, {'主題數': '8', '其他': '未知'});
    expect(ProfileStatistics.fromFields({'统计信息': '主题数 未知'}).fields, {
      '统计信息': '主题数 未知',
    });
  });
  for (final (size, scale) in [
    (const Size(390, 844), 1.0),
    (const Size(960, 640), 1.3),
    (const Size(390, 844), 1.6),
  ]) {
    testWidgets(
      'production personal profile renders separate counter values and labels at $size/$scale',
      (tester) async {
        const raw = '好友数 12 | 主题数 37 | 回帖数 284 | 未知指标 保留';
        await mountAccount(
          tester,
          size: size,
          scale: scale,
          fields: {...accountFields, '统计信息': raw},
        );
        expect(find.text(raw), findsNothing);
        expect(find.text('社区统计'), findsOneWidget);
        for (final value in [
          '12',
          '37',
          '284',
          '好友数',
          '主题数',
          '回帖数',
          '未知指标 保留',
        ]) {
          expect(find.text(value), findsOneWidget);
        }
        expect(find.byType(SettingsStatistics), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
