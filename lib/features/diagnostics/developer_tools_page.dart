/// 隐藏的开发者工具入口。
///
/// 普通用户看不到：设置页里没有任何入口，只有连续点「App version」7 下才会打开。
library;

import 'package:flutter/material.dart';

import 'ai_debug_page.dart';
import 'llm_log_page.dart';

class DeveloperToolsPage extends StatelessWidget {
  const DeveloperToolsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Developer tools')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.science_outlined, color: scheme.primary),
              title: const Text('AI pipeline test'),
              subtitle: const Text(
                  'Question → keywords → matched notes → prompt → answer'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const AiDebugPage()),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading:
                  Icon(Icons.receipt_long_outlined, color: scheme.primary),
              title: const Text('LLM call history'),
              subtitle: const Text(
                  'Every model call: prompt, response, time, result'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const LlmLogPage()),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
