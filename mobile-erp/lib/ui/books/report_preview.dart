// Flutter 3.50 deprecates its bundled Material exports; keep the SDK widgets.
// ignore_for_file: deprecated_member_use

import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../accounting/ledger.dart';
import '../../app_services.dart';
import '../../services/excel_report.dart';
import '../../services/pdf_reports.dart';
import '../erp_theme.dart';
import '../erp_widgets.dart';
import '../help.dart';
import '../shell.dart';
import '../ui_kit.dart';

const reportPreviewHelp = [
  HelpItem(
    '',
    'معاينة التقرير قبل حفظه أو إرساله. PDF يُعرض بصفحاته كما ستُطبع، وExcel يُعرض جدولًا كما في الملف. بدّل بينهما من الأعلى.',
  ),
  HelpItem(
    '',
    '«حفظ» يحفظ الملف في الهاتف، و«إرسال» يفتح المشاركة (واتساب، البريد، Drive…). زر الطابعة يطبع PDF عبر طابعات الهاتف.',
  ),
  HelpItem('', 'كبّر صفحة PDF بلمستين، وحرّك جدول Excel يمينًا ويسارًا.'),
];

/// Builds [doc] and opens its preview: saving and sending are done from
/// there (owner's request, 1.1.1: no report leaves the app unseen).
Future<void> previewReport(
  BuildContext context,
  String name,
  Future<ReportDoc> Function(AppServices s) doc, {
  bool excel = false,
}) async {
  final s = AppScope.read(context);
  final ReportDoc d;
  try {
    d = await doc(s);
  } on LedgerException catch (e) {
    if (context.mounted) showToast(context, e.message, ToastType.error);
    return;
  } catch (e) {
    if (context.mounted) {
      showToast(context, 'تعذر إنشاء التقرير: $e', ToastType.error);
    }
    return;
  }
  if (!context.mounted) return;
  await Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder:
          (_) => ReportPreviewPage(
            name: name,
            doc: d,
            workspace: s.workspace.name,
            excel: excel,
          ),
    ),
  );
}

/// «معاينة»: the report as PDF pages or as its Excel sheet, then «حفظ» or
/// «إرسال».
class ReportPreviewPage extends StatefulWidget {
  const ReportPreviewPage({
    super.key,
    required this.name,
    required this.doc,
    required this.workspace,
    this.excel = false,
  });
  final String name;
  final ReportDoc doc;
  final String workspace;
  final bool excel;
  @override
  State<ReportPreviewPage> createState() => _ReportPreviewPageState();
}

class _ReportPreviewPageState extends State<ReportPreviewPage> {
  late bool _excel = widget.excel;
  Future<Uint8List>? _pdf;
  Uint8List? _xlsx;
  bool _busy = false;

  Future<Uint8List> get _pdfBytes =>
      _pdf ??= PdfReports.load().then((p) => p.render(widget.doc));

  Uint8List get _xlsxBytes => _xlsx ??= excelReport(widget.doc);

  Future<Uint8List> _bytes() async => _excel ? _xlsxBytes : await _pdfBytes;

  String get _ext => _excel ? 'xlsx' : 'pdf';

  /// «كشف الصندوق الرئيسي الشركة 2026-12-02.pdf».
  String get _fileName =>
      '${'${widget.name} ${widget.workspace} ${Ledger.today()}'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')}.$_ext';

  Future<void> _run(Future<void> Function() op, String error) async {
    setState(() => _busy = true);
    try {
      await op();
    } catch (e) {
      if (mounted) showToast(context, '$error: $e', ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _run(() async {
    final saved = await FilePicker.platform.saveFile(
      dialogTitle: 'حفظ التقرير',
      fileName: _fileName,
      type: FileType.custom,
      allowedExtensions: [_ext],
      bytes: await _bytes(),
    );
    if (saved != null && mounted) {
      showToast(context, 'حُفظ التقرير', ToastType.success);
    }
  }, 'تعذر الحفظ');

  Future<void> _send() => _run(() async {
    final bytes = await _bytes();
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            bytes,
            name: _fileName,
            mimeType:
                _excel
                    ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
                    : 'application/pdf',
          ),
        ],
        fileNameOverrides: [_fileName],
        title: widget.doc.title,
        subject: widget.doc.title,
      ),
    );
  }, 'تعذر الإرسال');

  Future<void> _print() => _run(
    () => Printing.layoutPdf(onLayout: (_) => _pdfBytes, name: _fileName),
    'تعذرت الطباعة',
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Tw.paper,
    body: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScreenHeader(
            title: 'معاينة التقرير',
            help: () => reportPreviewHelp,
            actions: [
              if (!_excel)
                IconButton(
                  tooltip: 'طباعة',
                  onPressed: _busy ? null : _print,
                  icon: Icon(Icons.print_outlined, size: 23, color: Tw.ink2),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.doc.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Ds.body.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                SegmentedChoice(
                  options: const ['PDF', 'Excel'],
                  selected: _excel ? 1 : 0,
                  onChanged: (i) => setState(() => _excel = i == 1),
                ),
              ],
            ),
          ),
          Expanded(
            child:
                _excel
                    ? ExcelPreview(lines: excelLines(widget.doc))
                    : PdfPreview(
                      key: const ValueKey('pdf'),
                      build: (_) => _pdfBytes,
                      initialPageFormat: PdfPageFormat.a4,
                      useActions: false,
                      allowPrinting: false,
                      allowSharing: false,
                      canChangePageFormat: false,
                      canChangeOrientation: false,
                      canDebug: false,
                      dynamicLayout: false,
                      maxPageWidth: 700,
                      pdfFileName: _fileName,
                      scrollViewDecoration: BoxDecoration(color: Tw.surface2),
                      pdfPreviewPageDecoration: const BoxDecoration(
                        color: Colors.white,
                        boxShadow: [
                          BoxShadow(
                            color: Color(0x22000000),
                            blurRadius: 6,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      loadingWidget: const Center(
                        child: CircularProgressIndicator(),
                      ),
                      onError:
                          (context, error) => Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                'تعذر عرض الصفحات: $error',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Tw.danger),
                              ),
                            ),
                          ),
                    ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: Tw.surface,
              border: Border(top: BorderSide(color: Tw.rule)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: ErpButton(
                    label: 'حفظ',
                    icon: Icons.save_alt,
                    kind: ErpButtonKind.indigoSoft,
                    onPressed: _busy ? null : _save,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ErpButton(
                    label: 'إرسال',
                    icon: Icons.send_outlined,
                    loading: _busy,
                    onPressed: _busy ? null : _send,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// The Excel sheet of a report as a grid (column letters, row numbers,
/// right to left), the same lines [excelReport] writes.
class ExcelPreview extends StatelessWidget {
  const ExcelPreview({super.key, required this.lines});
  final List<ExcelLine> lines;

  static const _numberWidth = 38.0;
  static const _firstWidth = 220.0;
  static const _width = 118.0;
  static const _height = 34.0;

  static String _letter(int i) =>
      i < 26
          ? String.fromCharCode(65 + i)
          : '${_letter(i ~/ 26 - 1)}${String.fromCharCode(65 + i % 26)}';

  @override
  Widget build(BuildContext context) {
    var cols = 2;
    for (final l in lines) {
      if (l.cells.length > cols) cols = l.cells.length;
    }
    final total = _numberWidth + _firstWidth + (cols - 1) * _width;
    final grid = Tw.rule;
    Widget cell(
      String text,
      double width, {
      Color? bg,
      bool bold = false,
      bool number = false,
      bool center = false,
      double size = 13,
      Color? color,
    }) => Container(
      width: width,
      height: _height,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment:
          center
              ? Alignment.center
              : (number
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart),
      decoration: BoxDecoration(
        color: bg,
        border: Border(
          left: BorderSide(color: grid, width: 0.6),
          bottom: BorderSide(color: grid, width: 0.6),
        ),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textDirection: number ? TextDirection.ltr : null,
        style: TextStyle(
          fontSize: size,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          color: color ?? Tw.ink,
          fontFeatures: number ? const [FontFeature.tabularFigures()] : null,
        ),
      ),
    );

    final header = Row(
      children: [
        cell('', _numberWidth, bg: Tw.surface2),
        for (var c = 0; c < cols; c++)
          cell(
            _letter(c),
            c == 0 ? _firstWidth : _width,
            bg: Tw.surface2,
            center: true,
            color: Tw.ink2,
            size: 12,
          ),
      ],
    );

    return Container(
      color: Tw.surface,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: total,
          child: Column(
            children: [
              header,
              Expanded(
                child: ListView.builder(
                  itemCount: lines.length,
                  itemBuilder: (_, r) {
                    final l = lines[r];
                    final head = l.style == ExcelLineStyle.head;
                    final bold = l.style != ExcelLineStyle.plain;
                    final number = cell(
                      '${r + 1}',
                      _numberWidth,
                      bg: Tw.surface2,
                      center: true,
                      color: Tw.ink2,
                      size: 12,
                    );
                    // A one-cell line (title, notes) runs over the empty
                    // cells after it, as in Excel.
                    if (l.cells.length == 1) {
                      return Row(
                        children: [
                          number,
                          cell(
                            l.cells.first,
                            total - _numberWidth,
                            bold: bold,
                            size: l.style == ExcelLineStyle.title ? 15 : 13,
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        number,
                        for (var c = 0; c < cols; c++)
                          cell(
                            c < l.cells.length ? l.cells[c] : '',
                            c == 0 ? _firstWidth : _width,
                            bg: head ? Tw.accentSoft : null,
                            bold: bold,
                            number: c < l.cells.length && l.isNumber(c),
                            size: l.style == ExcelLineStyle.title ? 15 : 13,
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
