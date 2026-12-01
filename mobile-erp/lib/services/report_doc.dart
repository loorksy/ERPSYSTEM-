/// A report as data (1.1): built once, rendered to PDF ([PdfReports]) or
/// to Excel ([excelReport]).
library;

/// One table of a report.
class PdfTable {
  const PdfTable({
    this.title,
    required this.headers,
    required this.rows,
    this.total,
    this.widths,
  });
  final String? title;
  final List<String> headers;
  final List<List<String>> rows;
  final List<String>? total;

  /// Relative column widths (the first column, the name, is usually wider).
  final List<double>? widths;
}

typedef ReportTable = PdfTable;

class ReportDoc {
  const ReportDoc({
    required this.title,
    required this.subtitle,
    required this.tables,
    this.summary = const [],
    this.note,
    this.words,
    this.signatures = const [],
  });
  final String title;
  final String subtitle;
  final List<PdfTable> tables;

  /// (label, value) figures at the top.
  final List<(String, String)> summary;
  final String? note;

  /// A line of the amount in words (a voucher's «تفقيط»).
  final String? words;

  /// Signature boxes at the bottom (a voucher).
  final List<String> signatures;
}
