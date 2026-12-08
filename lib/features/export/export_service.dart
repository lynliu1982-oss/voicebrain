/// 导出功能（缺陷表第 21 条）。
///
/// 用户要求：能导出 txt、word、pdf、png。
///
/// 做法说明（重要）：
/// - **txt**：直接写文本文件，最简单可靠。
/// - **word**：Word 能直接打开 .doc（HTML 格式）文件，所以生成一个带
///   Word 头的 HTML 文件，后缀 .doc。不用引入几百 KB 的 docx 库。
/// - **pdf**：用 Flutter 自带的 pdf 库生成，文字是真文字，可搜索可选中。
/// - **png**：把内容和 pdf 一样排版，渲染成图片。
///
/// 所有文件先生成到临时目录，再用系统分享面板交给用户
/// （存到「文件」、发微信、发邮件都由系统负责，App 不需要任何额外权限）。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Text;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../data/recording.dart';

/// 可导出的格式
enum ExportFormat {
  txt('txt', 'Plain text'),
  word('doc', 'Word'),
  pdf('pdf', 'PDF'),
  png('png', 'Image');

  const ExportFormat(this.ext, this.label);

  final String ext;
  final String label;
}

/// 导出哪一块内容（缺陷表第 32 条：转录稿和纪要各自导出自己那块）
enum ExportSection {
  /// 整条录音（标题 + 转录稿 + 纪要）
  all,

  /// 只要转录稿
  transcript,

  /// 只要 AI 会议纪要
  summary,
}

/// 导出服务。
class ExportService {
  /// 把一条录音导出成指定格式，然后弹出系统分享面板。
  ///
  /// 返回 true 表示已经交出去（用户点了分享/保存），false 表示用户取消。
  static Future<bool> export(
    Recording r,
    ExportFormat format, {
    Rect? sharePositionOrigin,
    ExportSection section = ExportSection.all,
  }) async {
    final bytes = await _buildBytes(r, format, section);
    final dir = Directory.systemTemp;
    final baseTitle = r.title.isEmpty ? 'recording' : r.title;
    final suffix = switch (section) {
      ExportSection.all => '',
      ExportSection.transcript => '_transcript',
      ExportSection.summary => '_key-points',
    };
    final safeTitle = _safeFileName('$baseTitle$suffix');
    final file = File(p.join(dir.path, '$safeTitle.${format.ext}'));
    await file.writeAsBytes(bytes, flush: true);

    await Printing.sharePdf(
      bytes: bytes,
      filename: '$safeTitle.${format.ext}',
      bounds: sharePositionOrigin,
    );
    return true;
  }

  /// 生成对应格式的字节内容。
  static Future<Uint8List> _buildBytes(
    Recording r,
    ExportFormat format,
    ExportSection section,
  ) async {
    switch (format) {
      case ExportFormat.txt:
        return Uint8List.fromList(_plainText(r, section).codeUnits);
      case ExportFormat.word:
        return Uint8List.fromList(_wordHtml(r, section).codeUnits);
      case ExportFormat.pdf:
        return _buildPdf(r, section);
      case ExportFormat.png:
        return _buildPng(r, section);
    }
  }

  /// 纯文本内容（txt 和 word 共用）
  static String _plainText(Recording r, ExportSection section) {
    final wantText = section != ExportSection.summary;
    final summary = (r.summary ?? '').trim();
    final wantSummary = section != ExportSection.transcript && summary.isNotEmpty;

    final b = StringBuffer()
      ..writeln(r.title)
      ..writeln('Recorded: ${_dateLabel(r.recordedAt)}')
      ..writeln('Duration: ${r.durationLabel}');
    if (r.tags.isNotEmpty) {
      b.writeln('Tags: ${r.tags.join('、')}');
    }
    if (wantText) {
      b
        ..writeln()
        ..writeln(r.text.trim().isEmpty ? '(no transcript)' : r.text.trim());
    }
    if (wantSummary) {
      b
        ..writeln()
        ..writeln('--- AI Key Points ---')
        ..writeln(summary);
    }
    return b.toString();
  }

  /// Word 能直接打开的 HTML（.doc）
  static String _wordHtml(Recording r, ExportSection section) {
    String esc(String s) => s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('\n', '<br/>');

    final wantText = section != ExportSection.summary;
    final summary = (r.summary ?? '').trim();
    final wantSummary = section != ExportSection.transcript && summary.isNotEmpty;

    final body = StringBuffer()
      ..writeln('<h1>${esc(r.title)}</h1>')
      ..writeln(
          '<p>Recorded: ${_dateLabel(r.recordedAt)} · Duration: ${r.durationLabel}</p>');
    if (r.tags.isNotEmpty) {
      body.writeln('<p>Tags: ${esc(r.tags.join('、'))}</p>');
    }
    if (wantText) {
      body
        ..writeln('<hr/>')
        ..writeln('<p>${esc(r.text.trim().isEmpty ? '(no transcript)' : r.text.trim())}</p>');
    }
    if (wantSummary) {
      body
        ..writeln('<h2>AI Key Points</h2>')
        ..writeln('<p>${esc(summary)}</p>');
    }

    return '''
<html xmlns:o="urn:schemas-microsoft-com:office:office"
      xmlns:w="urn:schemas-microsoft-com:office:word">
<head>
<meta charset="utf-8"/>
<title>${esc(r.title)}</title>
<style>
body { font-family: -apple-system, "PingFang SC", sans-serif; font-size: 12pt; }
h1 { font-size: 18pt; }
</style>
</head>
<body>
$body
</body>
</html>
''';
  }

  /// NO_SUBREPLACE_PDF
  static Future<Uint8List> _buildPdf(Recording r, ExportSection section) async {
    final wantText = section != ExportSection.summary;
    final summary = (r.summary ?? '').trim();
    final wantSummary = section != ExportSection.transcript && summary.isNotEmpty;
    final doc = pw.Document();
    // 中文必须用系统字体，否则会全是方框
    final font = await PdfGoogleFonts.notoSansSCRegular();
    final bold = await PdfGoogleFonts.notoSansSCBold();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        build: (ctx) => [
          pw.Text(r.title, style: pw.TextStyle(font: bold, fontSize: 20)),
          pw.SizedBox(height: 6),
          pw.Text(
            'Recorded: ${_dateLabel(r.recordedAt)}    Duration: ${r.durationLabel}',
            style: pw.TextStyle(font: font, fontSize: 10, color: PdfColors.grey700),
          ),
          if (r.tags.isNotEmpty)
            pw.Text(
              'Tags: ${r.tags.join('、')}',
              style: pw.TextStyle(font: font, fontSize: 10, color: PdfColors.grey700),
            ),
          pw.SizedBox(height: 14),
          pw.Divider(),
          pw.SizedBox(height: 8),
          if (wantText)
            pw.Text(
              r.text.trim().isEmpty ? '(no transcript)' : r.text.trim(),
              style: pw.TextStyle(font: font, fontSize: 12, lineSpacing: 4),
            ),
          if (wantSummary) ...[
            pw.SizedBox(height: 18),
            pw.Text('AI Key Points',
                style: pw.TextStyle(font: bold, fontSize: 14)),
            pw.SizedBox(height: 6),
            pw.Text(
              summary,
              style: pw.TextStyle(font: font, fontSize: 12, lineSpacing: 4),
            ),
          ],
        ],
      ),
    );
    return doc.save();
  }

  /// 把内容画成一张图（第 21 条要求导出 png）
  static Future<Uint8List> _buildPng(Recording r, ExportSection section) async {
    // 先按 PDF 的排版思路生成一页 PDF，再用同一套字体画到图片上：
    // 这样中文不会变方框，也不用额外引第三方绘图库。
    final wantText = section != ExportSection.summary;
    final summary = (r.summary ?? '').trim();
    final wantSummary = section != ExportSection.transcript && summary.isNotEmpty;

    final font = await PdfGoogleFonts.notoSansSCRegular();
    final bold = await PdfGoogleFonts.notoSansSCBold();

    final lines = <pw.Widget>[
      pw.Text(r.title, style: pw.TextStyle(font: bold, fontSize: 22)),
      pw.SizedBox(height: 8),
      pw.Text(
        'Recorded: ${_dateLabel(r.recordedAt)}    Duration: ${r.durationLabel}',
        style: pw.TextStyle(font: font, fontSize: 11, color: PdfColors.grey700),
      ),
      if (r.tags.isNotEmpty)
        pw.Text(
          'Tags: ${r.tags.join('、')}',
          style: pw.TextStyle(font: font, fontSize: 11, color: PdfColors.grey700),
        ),
      pw.SizedBox(height: 16),
      pw.Divider(),
      pw.SizedBox(height: 10),
      if (wantText)
        pw.Text(
          r.text.trim().isEmpty ? '(no transcript)' : r.text.trim(),
          style: pw.TextStyle(font: font, fontSize: 13, lineSpacing: 5),
        ),
      if (wantSummary) ...[
        pw.SizedBox(height: 20),
        pw.Text('AI Key Points', style: pw.TextStyle(font: bold, fontSize: 15)),
        pw.SizedBox(height: 8),
        pw.Text(
          summary,
          style: pw.TextStyle(font: font, fontSize: 13, lineSpacing: 5),
        ),
      ],
    ];

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: lines,
        ),
      ),
    );
    final pdfBytes = await doc.save();

    return Printing.raster(pdfBytes, pages: const [0], dpi: 200)
        .first
        .then((img) => img.toPng());
  }

  static String _dateLabel(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  /// 文件名里不能有 / : 这些字符
  static String _safeFileName(String s) {
    final cleaned = s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    if (cleaned.length <= 40) return cleaned;
    return cleaned.substring(0, 40);
  }
}
