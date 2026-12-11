/// 导出选择面板（第 21 条）。
///
/// 用户在详情页点「导出」，弹出这个面板选格式：
/// 纯文本 / Word / PDF / 图片。
library;

import 'package:flutter/material.dart' hide Text;
import '../../../i18n/strings.dart';
import '../../../i18n/ttext.dart';

import '../../data/recording.dart';
import 'export_service.dart';

Future<void> showExportSheet(
  BuildContext context,
  Recording recording, {
  ExportSection section = ExportSection.all,
}) async {
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null
      ? null
      : box.localToGlobal(Offset.zero) & box.size;

  final format = await showModalBottomSheet<ExportFormat>(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _ExportSheet(section: section),
  );

  if (format == null || !context.mounted) return;

  try {
    await ExportService.export(
      recording,
      format,
      sharePositionOrigin: origin,
      section: section,
    );
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Export failed: $e')),
    );
  }
}

class _ExportSheet extends StatelessWidget {
  const _ExportSheet({this.section = ExportSection.all});

  final ExportSection section;

  String get _title => switch (section) {
        ExportSection.all => tr('Export'),
        ExportSection.transcript => tr('Export transcript'),
        ExportSection.summary => tr('Export key points'),
      };

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFE0DCD2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              _title,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              tr('Pick a format. The share sheet opens next so you can save, message or email it.'),
              style: TextStyle(fontSize: 12, height: 1.5, color: Color(0xFF8A8A85)),
            ),
            const SizedBox(height: 16),
            _ExportTile(
              format: ExportFormat.txt,
              desc: tr('Plain text, opens anywhere'),
            ),
            _ExportTile(
              format: ExportFormat.word,
              desc: tr('Editable in Word'),
            ),
            _ExportTile(
              format: ExportFormat.pdf,
              desc: tr('Fixed layout, good for print or sharing'),
            ),
            _ExportTile(
              format: ExportFormat.png,
              desc: tr('One image, easy to paste into chats'),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(tr('Cancel')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExportTile extends StatelessWidget {
  const _ExportTile({required this.format, required this.desc});

  final ExportFormat format;
  final String desc;

  IconData get _icon {
    switch (format) {
      case ExportFormat.txt:
        return Icons.text_snippet_outlined;
      case ExportFormat.word:
        return Icons.description_outlined;
      case ExportFormat.pdf:
        return Icons.picture_as_pdf_outlined;
      case ExportFormat.png:
        return Icons.image_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(_icon, size: 22),
      title: Text(
        trArgs('{0} (.{1})', [format.label, format.ext]),
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        desc,
        style: const TextStyle(fontSize: 12, color: Color(0xFF8A8A85)),
      ),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: () => Navigator.of(context).pop(format),
    );
  }
}
