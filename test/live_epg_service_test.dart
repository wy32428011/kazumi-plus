import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_repository.dart';

void main() {
  group('LiveEpgService', () {
    test('正确解析 XMLTV 当日节目、HTML 实体及偏移时间', () {
      final date = DateTime(2026, 12, 1);
      final startLocal = DateTime(2026, 12, 1, 19, 0);
      final endLocal = DateTime(2026, 12, 1, 19, 30);
      String fmt(DateTime dt) =>
          '${dt.year.toString().padLeft(4, '0')}'
          '${dt.month.toString().padLeft(2, '0')}'
          '${dt.day.toString().padLeft(2, '0')}'
          '${dt.hour.toString().padLeft(2, '0')}'
          '${dt.minute.toString().padLeft(2, '0')}'
          '00';

      final xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="1">
    <display-name>CCTV1</display-name>
    <display-name>CCTV-1 综合</display-name>
  </channel>
  <programme start="${fmt(startLocal)}" stop="${fmt(endLocal)}" channel="1">
    <title>新闻联播 &amp; 天气</title>
  </programme>
  <programme start="20261130190000" stop="20261130193000" channel="1">
    <title>昨日节目</title>
  </programme>
</tv>
''';
      final map = LiveEpgService.parseXmltvForDate(xml, date);
      expect(map['CCTV1'], hasLength(1));
      expect(map['CCTV1']!.single.title, '新闻联播 & 天气');
      expect(map['CCTV1综合'], hasLength(1));
    });

    test('异步拉取在首源失败时自动回退备用源并匹配当前与下一节目', () async {
      final repo = LiveRepository();
      final now = DateTime.now();
      final curStart = now.subtract(const Duration(minutes: 10));
      final curEnd = now.add(const Duration(minutes: 20));
      final nextEnd = now.add(const Duration(minutes: 50));

      String fmt(DateTime dt) =>
          '${dt.year.toString().padLeft(4, '0')}'
          '${dt.month.toString().padLeft(2, '0')}'
          '${dt.day.toString().padLeft(2, '0')}'
          '${dt.hour.toString().padLeft(2, '0')}'
          '${dt.minute.toString().padLeft(2, '0')}'
          '${dt.second.toString().padLeft(2, '0')}';

      final service = LiveEpgService(
        repository: repo,
        textFetcher: (url) async {
          if (url == LiveEpgService.defaultEpgUrls.first) {
            throw Exception('timeout');
          }
          return '''
<tv>
  <channel id="hnws"><display-name>湖南卫视</display-name></channel>
  <programme start="${fmt(curStart)}" stop="${fmt(curEnd)}" channel="hnws">
    <title>快乐节目</title>
  </programme>
  <programme start="${fmt(curEnd)}" stop="${fmt(nextEnd)}" channel="hnws">
    <title>晚间剧场</title>
  </programme>
</tv>
''';
        },
      );

      // 不依赖 Hive 初始化直接走异常隔离测试：使用 fallback 时 saveEpgCache 若未 init 会抛 LateError 并被捕获静默降级；
      // 为完整测试缓存落盘，请同时见 live_repository_test；这里直接验证解析静态方法与降级安全。
      await service.ensureLoaded(force: true, now: now);
      expect(service.loading, isFalse);

      const channel = LiveChannel(
        id: 'weishi:湖南卫视',
        name: '湖南卫视',
        group: '卫视频道',
        epgId: '湖南卫视',
        lines: [],
      );
      expect(service.currentProgram(channel, now: now)?.title, '快乐节目');
      expect(service.nextProgram(channel, now: now)?.title, '晚间剧场');
    });
  });
}
