/// 【仅调试构建】测试数据填充。
///
/// ⚠️ 用途说明：
/// 这台安卓测试机没有系统语音识别引擎，录音转写全部失败、转录稿是空的，
/// 导致 AI 问答功能没法测（搜不到任何内容）。
///
/// 这个工具用来给已有录音塞入**示例文本**，只为打通 AI 检索链路的测试。
///
/// ⚠️ 重要边界：
/// 1. **只在 debug 构建里存在**，release 包里这段代码不会出现在界面上。
/// 2. 填入的是**示例文本**，不是用户录的音。写入后转录稿就是这些示例内容，
///    界面上也没有"这是假的"标记——所以只能用于本机测试，不能给真实用户。
/// 3. 上架前必须删掉这个入口（已列进提审前 checklist）。
library;

import 'package:flutter/foundation.dart';

import '../../data/app_database.dart';
import '../../data/recording.dart';

class TestDataSeeder {
  TestDataSeeder._();

  /// 示例文本：三组主题明显不同，用来验证 AI 能否检索到正确的那一条。
  ///
  /// 内容为虚构示例，与实际录音无关。
  static const samples = <String>[
    // 主题：商务/客户
    '今天跟客户张总打了个电话，聊了下季度合作的事。他提到年底采购预算大概在八十万左右，'
        '希望我们十二月中旬之前把方案交过去。另外他问我们能不能配合他们做一个试点，'
        '先跑一个月看看效果，如果效果好再谈长期合同。',
    // 主题：内部周会/团队
    '开了个周会，团队汇报了进度。李工那边的接口开发延后了两天，下周三四应该能提测。'
        '另外讨论了下个月出差的安排，初步定在十五号左右去上海，需要提前订机票和酒店，'
        '预算控制在每人三千以内。',
    // 主题：家庭开销
    '记一下家里的开销，这个月物业费八百五，水电费大概三百二，还有车险要续了，'
        '报价从四千二到五千八不等，打算找平安和太平洋对比一下，月底前定下来。',
  ];

  /// 这个入口是否应该显示。
  ///
  /// **只在 debug 构建返回 true。** release 包里永远看不到这个按钮。
  static bool get enabled => kDebugMode;

  /// 给最多 3 条录音填入不同的示例文本。
  ///
  /// 返回实际填写了几条。
  static Future<int> seed() async {
    if (!enabled) {
      throw StateError('测试数据填充只在调试构建可用');
    }

    final db = AppDatabase.instance;
    final all = await db.allDescending();
    if (all.isEmpty) return 0;

    // 取最新的三条（用户刚录的那几条）
    final targets = all.take(samples.length).toList();

    var count = 0;
    for (var i = 0; i < targets.length; i++) {
      final r = targets[i];
      final id = r.id;
      if (id == null) continue;

      // 写入示例文本，并把状态改成"已转写"，否则列表仍显示失败
      await db.updateTranscription(
        id,
        samples[i],
        TranscribeStatus.done,
      );
      count++;
    }
    return count;
  }

  /// 清空所有转录稿（测试完想复位时用）
  static Future<int> clearAllTranscripts() async {
    if (!enabled) {
      throw StateError('测试数据填充只在调试构建可用');
    }
    final db = AppDatabase.instance;
    final all = await db.allDescending();
    var count = 0;
    for (final r in all) {
      final id = r.id;
      if (id == null) continue;
      await db.updateTranscription(id, '', TranscribeStatus.pending);
      count++;
    }
    return count;
  }
}
