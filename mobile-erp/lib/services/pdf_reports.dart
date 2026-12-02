import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../accounting/chart.dart';
import '../accounting/ledger.dart';
import '../accounting/reports.dart';
import 'report_doc.dart';
import 'report_docs.dart';

export 'report_doc.dart';
export 'report_docs.dart';

/// Right to left for text with Arabic letters, left to right for amounts,
/// codes and Latin text. (The pdf package shapes Arabic only right to
/// left: Arabic laid out left to right comes out reversed and spoils the
/// font's shaping for the rest of the document.)
pw.TextDirection textDirectionOf(String s) =>
    RegExp(
          r'[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]',
        ).hasMatch(s)
        ? pw.TextDirection.rtl
        : pw.TextDirection.ltr;

/// A4 Arabic reports (right to left, Tajawal for PDF): statements and the
/// financial statements, for sharing or printing (the web ERP's PDF suite).
class PdfReports {
  PdfReports(this.regular, this.bold);
  final pw.Font regular;
  final pw.Font bold;

  static PdfReports? _cached;

  /// The app's own font from the assets.
  static Future<PdfReports> load() async {
    if (_cached != null) return _cached!;
    // Tajawal with glyph boxes the pdf package lays out right to left
    // without moving words (tool/make_pdf_fonts.py).
    final r = await rootBundle.load(
      'assets/fonts/pdf/TajawalLorkPDF-Regular.ttf',
    );
    final b = await rootBundle.load('assets/fonts/pdf/TajawalLorkPDF-Bold.ttf');
    return _cached = PdfReports(pw.Font.ttf(r), pw.Font.ttf(b));
  }

  static const _ink = PdfColor.fromInt(0xff18212b);
  static const _ink2 = PdfColor.fromInt(0xff5b6573);
  static const _rule = PdfColor.fromInt(0xffdde2e8);
  static const _soft = PdfColor.fromInt(0xfff1f4f2);
  static const _accent = PdfColor.fromInt(0xff1f6b55);

  /// [doc] as a PDF.
  Future<Uint8List> render(ReportDoc doc) => build(
    title: doc.title,
    subtitle: doc.subtitle,
    tables: doc.tables,
    summary: doc.summary,
    note: doc.note,
    words: doc.words,
    signatures: doc.signatures,
  );

  Future<Uint8List> build({
    required String title,
    required String subtitle,
    required List<PdfTable> tables,
    List<(String, String)> summary = const [],
    String? note,
    String? words,
    List<String> signatures = const [],
  }) async {
    final doc = pw.Document(title: title, creator: 'LorkERP');
    final now = DateTime.now();
    final stamp =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    pw.TextStyle st(double size, {bool b = false, PdfColor color = _ink}) =>
        pw.TextStyle(font: b ? bold : regular, fontSize: size, color: color);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(32, 32, 32, 36),
        textDirection: pw.TextDirection.rtl,
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
        header:
            (ctx) =>
                ctx.pageNumber == 1
                    ? pw.SizedBox()
                    : pw.Padding(
                      padding: const pw.EdgeInsets.only(bottom: 8),
                      child: pw.Text(title, style: st(9, color: _ink2)),
                    ),
        footer:
            (ctx) => pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('LorkERP · $stamp', style: st(8, color: _ink2)),
                pw.Text(
                  '${ctx.pageNumber} / ${ctx.pagesCount}',
                  style: st(8, color: _ink2),
                ),
              ],
            ),
        build:
            (ctx) => [
              pw.Text(title, style: st(20, b: true)),
              pw.SizedBox(height: 4),
              pw.Text(subtitle, style: st(11, color: _ink2)),
              pw.SizedBox(height: 14),
              if (summary.isNotEmpty) ...[
                pw.Container(
                  padding: const pw.EdgeInsets.all(10),
                  decoration: const pw.BoxDecoration(
                    color: _soft,
                    borderRadius: pw.BorderRadius.all(pw.Radius.circular(8)),
                  ),
                  child: pw.Row(
                    children: [
                      for (final (label, value) in summary)
                        pw.Expanded(
                          child: pw.Column(
                            children: [
                              pw.Text(
                                value,
                                style: st(13, b: true),
                                textDirection: textDirectionOf(value),
                              ),
                              pw.SizedBox(height: 2),
                              pw.Text(label, style: st(9, color: _ink2)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                pw.SizedBox(height: 14),
              ],
              for (final t in tables) ...[
                if (t.title != null) ...[
                  pw.Text(t.title!, style: st(12.5, b: true, color: _accent)),
                  pw.SizedBox(height: 6),
                ],
                _table(t, st),
                pw.SizedBox(height: 14),
              ],
              if (words != null) ...[
                pw.Container(
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: _rule),
                    borderRadius: const pw.BorderRadius.all(
                      pw.Radius.circular(8),
                    ),
                  ),
                  child: pw.Text(words, style: st(11, b: true)),
                ),
                pw.SizedBox(height: 14),
              ],
              if (note != null) pw.Text(note, style: st(9, color: _ink2)),
              if (signatures.isNotEmpty) ...[
                pw.SizedBox(height: 40),
                pw.Row(
                  children: [
                    for (final sgn in signatures)
                      pw.Expanded(
                        child: pw.Column(
                          children: [
                            pw.Text(sgn, style: st(10, color: _ink2)),
                            pw.SizedBox(height: 34),
                            pw.Container(
                              height: 0.8,
                              margin: const pw.EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              color: _rule,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ],
      ),
    );
    return doc.save();
  }

  pw.Widget _table(
    PdfTable t,
    pw.TextStyle Function(double, {bool b, PdfColor color}) st,
  ) {
    final n = t.headers.length;
    final widths = t.widths ?? [3, for (var i = 1; i < n; i++) 1.4];
    // Amounts and codes are left to right; any Arabic text (a name, a
    // kind, a date with an Arabic month) stays right to left.
    pw.Widget cell(String s, int i, {bool head = false, bool b = false}) {
      final rtl = head || i == 0 || textDirectionOf(s) == pw.TextDirection.rtl;
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4.5),
        child: pw.Text(
          s,
          style: st(head ? 9 : 9.5, b: head || b, color: head ? _ink2 : _ink),
          // Every cell under its (right-aligned) header; numbers line up by
          // their last digits.
          textAlign: pw.TextAlign.right,
          textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
        ),
      );
    }

    return pw.Table(
      columnWidths: {
        for (var i = 0; i < n; i++) i: pw.FlexColumnWidth(widths[i]),
      },
      border: const pw.TableBorder(
        horizontalInside: pw.BorderSide(color: _rule, width: 0.5),
      ),
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: _soft),
          children: [
            for (var i = 0; i < n; i++) cell(t.headers[i], i, head: true),
          ],
        ),
        for (final r in t.rows)
          pw.TableRow(
            children: [
              for (var i = 0; i < n; i++) cell(i < r.length ? r[i] : '', i),
            ],
          ),
        if (t.total != null)
          pw.TableRow(
            decoration: const pw.BoxDecoration(
              border: pw.Border(top: pw.BorderSide(color: _ink, width: 0.8)),
            ),
            children: [
              for (var i = 0; i < n; i++)
                cell(i < t.total!.length ? t.total![i] : '', i, b: true),
            ],
          ),
      ],
    );
  }

  static String d(String? iso) => ReportDocs.d(iso);

  Future<Uint8List> statement({
    required String workspace,
    required Account account,
    required String? from,
    required String to,
    required int opening,
    required List<StatementLine> lines,
  }) => render(
    ReportDocs.statement(
      workspace: workspace,
      account: account,
      from: from,
      to: to,
      opening: opening,
      lines: lines,
    ),
  );

  Future<Uint8List> trialBalance(
    String workspace,
    TrialBalance tb,
    String date,
  ) => render(ReportDocs.trialBalance(workspace, tb, date));

  Future<Uint8List> incomeStatement(String workspace, IncomeStatement r) =>
      render(ReportDocs.incomeStatement(workspace, r));

  Future<Uint8List> balanceSheet(String workspace, BalanceSheet r) =>
      render(ReportDocs.balanceSheet(workspace, r));

  Future<Uint8List> parties(
    String workspace,
    String title,
    List<({Account account, String groupRole, int balance})> list,
  ) => render(ReportDocs.parties(workspace, title, list));
}
