part of axis_dashboard;

/// What an exported attendance sheet is about, printed above the table.
class AttendanceSheetExportInfo {
  final String teacherName;
  final MonthKey firstMonth;
  final MonthKey lastMonth;
  final DateTime exportedAt;

  /// The filters in effect, e.g. "Class: H2 Maths; Search: tan".
  final String filters;

  const AttendanceSheetExportInfo({
    required this.teacherName,
    required this.firstMonth,
    required this.lastMonth,
    required this.exportedAt,
    this.filters = '',
  });

  String get title => 'Attendance sheet: $teacherName';

  String get rangeLabel => firstMonth == lastMonth
      ? firstMonth.label
      : '${firstMonth.label} to ${lastMonth.label}';

  String get subtitle => [
    rangeLabel,
    if (filters.isNotEmpty) filters,
    'Exported ${DateFormat('d MMM yyyy HH:mm').format(exportedAt)}',
  ].join('  ·  ');

  /// A file name without extension, e.g. `attendance_Jane_Tan_2026-10_2026-12`.
  String get fileStem {
    final name = teacherName
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return 'attendance_${name}_${firstMonth.id}_${lastMonth.id}';
  }
}

/// A day's column header, on screen and in every export: DD/MM ("07/12").
String attendanceSheetDayLabel(DateTime day) => DateFormat('dd/MM').format(day);

/// The width, in characters, of a day column in the xlsx: the longest
/// header, plus room for the bold font and the cell's padding.
double attendanceXlsxDayColumnWidth(AttendanceSheet sheet) {
  var longest = 5;
  for (final day in sheet.days) {
    longest = max(longest, attendanceSheetDayLabel(day).length);
  }
  return longest + 4.0;
}

const List<AttendanceType> _legendOrder = [
  AttendanceType.presentPhysical,
  AttendanceType.presentOnline,
  AttendanceType.presentRecording,
  AttendanceType.absent,
];

// --- Excel ------------------------------------------------------------------

String _xmlEscape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// The spreadsheet column letters for a 0-based [index] (0 → A, 26 → AA).
String xlsxColumnName(int index) {
  var n = index + 1;
  final letters = StringBuffer();
  final chars = <String>[];
  while (n > 0) {
    final rem = (n - 1) % 26;
    chars.insert(0, String.fromCharCode(65 + rem));
    n = (n - 1) ~/ 26;
  }
  letters.writeAll(chars);
  return letters.toString();
}

/// Cell styles in styles.xml (index into cellXfs).
const int _xTitle = 1, _xHeader = 2, _xText = 3, _xNumber = 4, _xSubtitle = 5;

int _xAttendance(AttendanceType type) => 6 + _legendOrder.indexOf(type);

String _rgb(int argb) =>
    'FF${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

String _xlsxStyles() {
  final attendanceFills = [
    for (final type in _legendOrder)
      '<fill><patternFill patternType="solid"><fgColor rgb="${_rgb(attendanceColorValue(type))}"/><bgColor indexed="64"/></patternFill></fill>',
  ].join();
  final attendanceXfs = [
    for (var i = 0; i < _legendOrder.length; i++)
      '<xf numFmtId="0" fontId="0" fillId="${3 + i}" borderId="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>',
  ].join();
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<fonts count="3">'
      '<font><sz val="11"/><name val="Calibri"/></font>'
      '<font><b/><sz val="11"/><name val="Calibri"/></font>'
      '<font><b/><sz val="14"/><name val="Calibri"/></font>'
      '</fonts>'
      '<fills count="${3 + _legendOrder.length}">'
      '<fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFE4E4EA"/><bgColor indexed="64"/></patternFill></fill>'
      '$attendanceFills'
      '</fills>'
      '<borders count="2">'
      '<border><left/><right/><top/><bottom/><diagonal/></border>'
      '<border><left style="thin"><color rgb="FFB0B0B8"/></left><right style="thin"><color rgb="FFB0B0B8"/></right><top style="thin"><color rgb="FFB0B0B8"/></top><bottom style="thin"><color rgb="FFB0B0B8"/></bottom><diagonal/></border>'
      '</borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="${6 + _legendOrder.length}">'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
      '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" wrapText="1"/></xf>'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1"/>'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment horizontal="center"/></xf>'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      '$attendanceXfs'
      '</cellXfs>'
      '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
      '</styleSheet>';
}

String _xCell(String ref, String text, int style) =>
    '<c r="$ref" t="inlineStr" s="$style"><is><t xml:space="preserve">${_xmlEscape(text)}</t></is></c>';

/// The sheet as an Excel workbook: the same rows, columns and cell colours
/// as on screen, with the name, class and level columns and the header row
/// frozen, and a legend below.
Uint8List attendanceSheetToXlsx(
  AttendanceSheet sheet,
  AttendanceSheetExportInfo info,
) {
  const headerRow = 4;
  final rows = StringBuffer();
  void row(int number, String cells, {double? height}) => rows.write(
    '<row r="$number"${height == null ? '' : ' ht="$height" customHeight="1"'}>$cells</row>',
  );

  row(1, _xCell('A1', info.title, _xTitle), height: 22);
  row(2, _xCell('A2', info.subtitle, _xSubtitle));
  final header = StringBuffer()
    ..write(_xCell('A$headerRow', 'Student Name', _xHeader))
    ..write(_xCell('B$headerRow', 'Class', _xHeader))
    ..write(_xCell('C$headerRow', 'Level', _xHeader));
  for (var i = 0; i < sheet.days.length; i++) {
    header.write(
      _xCell(
        '${xlsxColumnName(3 + i)}$headerRow',
        attendanceSheetDayLabel(sheet.days[i]),
        _xHeader,
      ),
    );
  }
  row(headerRow, header.toString(), height: 32);

  var r = headerRow;
  for (final entry in sheet.rows) {
    r++;
    final cells = StringBuffer()
      ..write(_xCell('A$r', entry.studentName, _xText))
      ..write(_xCell('B$r', entry.className, _xText))
      ..write(_xCell('C$r', entry.level?.label ?? '', _xText));
    for (var i = 0; i < sheet.days.length; i++) {
      final ref = '${xlsxColumnName(3 + i)}$r';
      final cell = entry.cells[sheet.days[i]];
      if (cell == null) {
        cells.write('<c r="$ref" s="$_xNumber"/>');
      } else if (cell.attended == 0) {
        cells.write('<c r="$ref" s="${_xAttendance(cell.status)}"/>');
      } else {
        cells.write(
          '<c r="$ref" s="${_xAttendance(cell.status)}"><v>${cell.attended}</v></c>',
        );
      }
    }
    row(r, cells.toString());
  }

  r += 2;
  row(
    r,
    _xCell(
      'A$r',
      'Legend (a number is the lessons attended that day)',
      _xHeader,
    ),
  );
  for (final type in _legendOrder) {
    r++;
    row(
      r,
      '<c r="A$r" s="${_xAttendance(type)}"/>${_xCell('B$r', attendanceTypeLabel(type), _xText)}',
    );
  }

  final columns = StringBuffer('<cols>')
    ..write('<col min="1" max="1" width="30" customWidth="1"/>')
    ..write('<col min="2" max="2" width="24" customWidth="1"/>')
    ..write('<col min="3" max="3" width="10" customWidth="1"/>');
  if (sheet.days.isNotEmpty) {
    columns.write(
      '<col min="4" max="${3 + sheet.days.length}" '
      'width="${attendanceXlsxDayColumnWidth(sheet)}" customWidth="1"/>',
    );
  }
  columns.write('</cols>');

  final worksheet =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheetViews><sheetView workbookViewId="0">'
      '<pane xSplit="3" ySplit="$headerRow" topLeftCell="D${headerRow + 1}" activePane="bottomRight" state="frozen"/>'
      '<selection pane="bottomRight"/>'
      '</sheetView></sheetViews>'
      '$columns'
      '<sheetData>$rows</sheetData>'
      '<pageSetup orientation="landscape"/>'
      '</worksheet>';

  const contentTypes =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '</Types>';
  const rootRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';
  const workbook =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="Attendance" sheetId="1" r:id="rId1"/></sheets>'
      '</workbook>';
  const workbookRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>';

  final archive = Archive();
  void add(String name, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  add('[Content_Types].xml', contentTypes);
  add('_rels/.rels', rootRels);
  add('xl/workbook.xml', workbook);
  add('xl/_rels/workbook.xml.rels', workbookRels);
  add('xl/styles.xml', _xlsxStyles());
  add('xl/worksheets/sheet1.xml', worksheet);
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

// --- PDF --------------------------------------------------------------------

const double _pdfCellPadding = 3;
const double _pdfHeaderFontSize = 7;

/// A day column's width in the PDF, in points: the widest DD/MM header in
/// [boldFont], plus the cell's padding, and never under 34.
double attendancePdfDayWidth(AttendanceSheet sheet, pw.Font boldFont) {
  // Measured in a scratch document: the real one builds its own copy.
  final font = boldFont.getFont(pw.Context(document: pdf.PdfDocument()));
  var widest = 0.0;
  for (final day in sheet.days) {
    final metrics = font.stringMetrics(attendanceSheetDayLabel(day));
    widest = max(widest, metrics.advanceWidth * _pdfHeaderFontSize);
  }
  return max(34.0, (widest + 2 * _pdfCellPadding + 4).ceilToDouble());
}

/// The sheet as a landscape PDF. Days that do not fit across a page carry on
/// in another block of the table, each repeating the name, class and level.
///
/// [loadAsset] loads the font files (the app's asset bundle by default); if it
/// fails or takes over 10 seconds the PDF uses the built-in font.
Future<Uint8List> attendanceSheetToPdf(
  AttendanceSheet sheet,
  AttendanceSheetExportInfo info, {
  Future<ByteData> Function(String key)? loadAsset,
}) async {
  final load = loadAsset ?? rootBundle.load;
  final format = pdf.PdfPageFormat.a4.landscape;
  const margin = 24.0, nameWidth = 130.0, classWidth = 100.0;
  const levelWidth = 44.0;
  // The app's font, so names outside basic Latin print.
  pw.ThemeData? theme;
  pw.Font? boldFont;
  try {
    final fonts = await Future.wait([
      load('assets/fonts/Urbanist/Urbanist-Regular.ttf'),
      load('assets/fonts/Urbanist/Urbanist-Bold.ttf'),
    ]).timeout(const Duration(seconds: 10));
    boldFont = pw.Font.ttf(fonts[1]);
    theme = pw.ThemeData.withFont(base: pw.Font.ttf(fonts[0]), bold: boldFont);
  } catch (error) {
    debugPrint('Attendance PDF falls back to the built-in font: $error');
  }
  final dayWidth = attendancePdfDayWidth(
    sheet,
    boldFont ?? pw.Font.helveticaBold(),
  );
  final perBlock = max(
    1,
    ((format.width - 2 * margin - nameWidth - classWidth - levelWidth) /
            dayWidth)
        .floor(),
  ).toInt();
  final blocks = <List<DateTime>>[
    for (var i = 0; i < sheet.days.length; i += perBlock)
      sheet.days.sublist(i, min(i + perBlock, sheet.days.length)),
  ];
  if (blocks.isEmpty) blocks.add(const <DateTime>[]);

  final text = pw.TextStyle(fontSize: 7);
  final bold = pw.TextStyle(
    fontSize: _pdfHeaderFontSize,
    fontWeight: pw.FontWeight.bold,
  );
  pw.Widget cell(
    String value, {
    pw.TextStyle? style,
    int? color,
    bool center = false,
    int maxLines = 2,
  }) => pw.Container(
    color: color == null ? null : pdf.PdfColor.fromInt(color),
    padding: const pw.EdgeInsets.symmetric(
      horizontal: _pdfCellPadding,
      vertical: 3,
    ),
    alignment: center ? pw.Alignment.center : pw.Alignment.centerLeft,
    child: pw.Text(value, style: style ?? text, maxLines: maxLines),
  );

  final document = pw.Document(title: info.title);
  document.addPage(
    pw.MultiPage(
      theme: theme,
      pageFormat: format,
      margin: const pw.EdgeInsets.all(margin),
      header: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            info.title,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 2),
          pw.Text(info.subtitle, style: const pw.TextStyle(fontSize: 8)),
          pw.SizedBox(height: 8),
        ],
      ),
      footer: (context) => pw.Row(
        children: [
          for (final type in _legendOrder) ...[
            pw.Container(
              width: 10,
              height: 10,
              color: pdf.PdfColor.fromInt(attendanceColorValue(type)),
            ),
            pw.SizedBox(width: 3),
            pw.Text(attendanceTypeLabel(type), style: text),
            pw.SizedBox(width: 10),
          ],
          pw.Spacer(),
          pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: text,
          ),
        ],
      ),
      build: (context) => [
        for (var b = 0; b < blocks.length; b++) ...[
          if (blocks.length > 1)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 4, top: 4),
              child: pw.Text(
                blocks[b].isEmpty
                    ? ''
                    : 'Days ${attendanceSheetDayLabel(blocks[b].first)} to '
                          '${attendanceSheetDayLabel(blocks[b].last)}',
                style: bold,
              ),
            ),
          pw.Table(
            border: pw.TableBorder.all(
              color: pdf.PdfColors.grey500,
              width: 0.4,
            ),
            columnWidths: {
              0: const pw.FixedColumnWidth(nameWidth),
              1: const pw.FixedColumnWidth(classWidth),
              2: const pw.FixedColumnWidth(levelWidth),
              for (var i = 0; i < blocks[b].length; i++)
                3 + i: pw.FixedColumnWidth(dayWidth),
            },
            children: [
              pw.TableRow(
                repeat: true,
                decoration: const pw.BoxDecoration(
                  color: pdf.PdfColor.fromInt(0xFFE4E4EA),
                ),
                children: [
                  cell('Student Name', style: bold),
                  cell('Class', style: bold),
                  cell('Level', style: bold),
                  for (final day in blocks[b])
                    cell(
                      attendanceSheetDayLabel(day),
                      style: bold,
                      center: true,
                      maxLines: 1,
                    ),
                ],
              ),
              for (final row in sheet.rows)
                pw.TableRow(
                  children: [
                    cell(row.studentName),
                    cell(row.className),
                    cell(row.level?.label ?? ''),
                    for (final day in blocks[b])
                      switch (row.cells[day]) {
                        null => cell(''),
                        final value => cell(
                          value.text,
                          color: attendanceColorValue(value.status),
                          center: true,
                        ),
                      },
                  ],
                ),
            ],
          ),
          pw.SizedBox(height: 12),
        ],
      ],
    ),
  );
  return document.save();
}

// --- Image ------------------------------------------------------------------

/// The style of a day's header in the PNG.
const TextStyle attendancePngHeaderStyle = TextStyle(
  fontSize: 10,
  fontFamily: 'Urbanist',
  fontWeight: FontWeight.w700,
);

/// A day column's width in the PNG: the widest DD/MM header, plus 8 px of
/// padding each side, and never under 48.
double attendancePngDayWidth(AttendanceSheet sheet) {
  var widest = 0.0;
  for (final day in sheet.days) {
    final painter = TextPainter(
      text: TextSpan(
        text: attendanceSheetDayLabel(day),
        style: attendancePngHeaderStyle,
      ),
      textDirection: ui.TextDirection.ltr,
      maxLines: 1,
    )..layout();
    widest = max(widest, painter.width);
    painter.dispose();
  }
  return max(48.0, (widest + 16).ceilToDouble());
}

/// The whole sheet (every row and day, not just what is scrolled into view)
/// drawn as a PNG, light background as on paper.
Future<Uint8List> attendanceSheetToPng(
  AttendanceSheet sheet,
  AttendanceSheetExportInfo info,
) async {
  const pad = 24.0, titleHeight = 56.0, headerHeight = 40.0;
  const rowHeight = 28.0, legendHeight = 40.0;
  const nameWidth = 220.0, classWidth = 170.0, levelWidth = 80.0;
  final dayWidth = attendancePngDayWidth(sheet);
  final tableWidth =
      nameWidth + classWidth + levelWidth + sheet.days.length * dayWidth;
  final width = max(tableWidth + 2 * pad, 640.0);
  final height =
      pad * 2 +
      titleHeight +
      headerHeight +
      sheet.rows.length * rowHeight +
      legendHeight;
  // Browsers cap a canvas side at about 16k pixels.
  final scale = min(2.0, 16000 / max(width, height));

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(scale);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width, height),
    Paint()..color = const Color(0xFFFFFFFF),
  );
  const ink = Color(attendanceTextColorValue);
  final gridPaint = Paint()
    ..color = const Color(0xFFB0B0B8)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.6;

  void label(
    String value,
    Rect box, {
    double size = 12,
    bool bold = false,
    bool center = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          color: ink,
          fontSize: size,
          fontFamily: 'Urbanist',
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
      textAlign: center ? TextAlign.center : TextAlign.left,
    )..layout(maxWidth: box.width - 8);
    final dx = center
        ? box.left + (box.width - painter.width) / 2
        : box.left + 4;
    painter.paint(
      canvas,
      Offset(dx, box.top + (box.height - painter.height) / 2),
    );
  }

  label(
    info.title,
    Rect.fromLTWH(pad, pad, width - 2 * pad, 26),
    size: 18,
    bold: true,
  );
  label(
    info.subtitle,
    Rect.fromLTWH(pad, pad + 26, width - 2 * pad, 22),
    size: 12,
  );

  final columnLefts = <double>[
    pad,
    pad + nameWidth,
    pad + nameWidth + classWidth,
  ];
  final firstDayLeft = pad + nameWidth + classWidth + levelWidth;
  var top = pad + titleHeight;
  canvas.drawRect(
    Rect.fromLTWH(pad, top, tableWidth, headerHeight),
    Paint()..color = const Color(0xFFE4E4EA),
  );
  label(
    'Student Name',
    Rect.fromLTWH(columnLefts[0], top, nameWidth, headerHeight),
    bold: true,
  );
  label(
    'Class',
    Rect.fromLTWH(columnLefts[1], top, classWidth, headerHeight),
    bold: true,
  );
  label(
    'Level',
    Rect.fromLTWH(columnLefts[2], top, levelWidth, headerHeight),
    bold: true,
  );
  for (var i = 0; i < sheet.days.length; i++) {
    label(
      attendanceSheetDayLabel(sheet.days[i]),
      Rect.fromLTWH(firstDayLeft + i * dayWidth, top, dayWidth, headerHeight),
      size: 10,
      bold: true,
      center: true,
    );
  }
  top += headerHeight;
  for (final row in sheet.rows) {
    label(
      row.studentName,
      Rect.fromLTWH(columnLefts[0], top, nameWidth, rowHeight),
    );
    label(
      row.className,
      Rect.fromLTWH(columnLefts[1], top, classWidth, rowHeight),
    );
    label(
      row.level?.label ?? '',
      Rect.fromLTWH(columnLefts[2], top, levelWidth, rowHeight),
    );
    for (var i = 0; i < sheet.days.length; i++) {
      final cell = row.cells[sheet.days[i]];
      if (cell == null) continue;
      final box = Rect.fromLTWH(
        firstDayLeft + i * dayWidth,
        top,
        dayWidth,
        rowHeight,
      );
      canvas.drawRect(
        box,
        Paint()..color = Color(attendanceColorValue(cell.status)),
      );
      label(cell.text, box, center: true);
    }
    top += rowHeight;
  }
  // Grid lines.
  final tableTop = pad + titleHeight;
  for (final x in [
    ...columnLefts,
    firstDayLeft,
    for (var i = 1; i <= sheet.days.length; i++) firstDayLeft + i * dayWidth,
  ]) {
    canvas.drawLine(Offset(x, tableTop), Offset(x, top), gridPaint);
  }
  for (
    var y = tableTop;
    y <= top + 0.1;
    y += y == tableTop ? headerHeight : rowHeight
  ) {
    canvas.drawLine(Offset(pad, y), Offset(pad + tableWidth, y), gridPaint);
  }
  // Legend.
  var x = pad;
  final legendTop = top + 12;
  for (final type in _legendOrder) {
    canvas.drawRect(
      Rect.fromLTWH(x, legendTop + 4, 16, 16),
      Paint()..color = Color(attendanceColorValue(type)),
    );
    canvas.drawRect(Rect.fromLTWH(x, legendTop + 4, 16, 16), gridPaint);
    final labelText = attendanceTypeLabel(type);
    label(labelText, Rect.fromLTWH(x + 18, legendTop, 160, 24));
    x += 30 + labelText.length * 7.5;
  }

  final image = await recorder.endRecording().toImage(
    (width * scale).ceil(),
    (height * scale).ceil(),
  );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

/// Saves [bytes] as a download named [fileName].
void downloadBytes(Uint8List bytes, String fileName, String mimeType) {
  final blob = web.Blob(
    <JSAny>[bytes.toJS].toJS,
    web.BlobPropertyBag(type: mimeType),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = fileName;
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  Future<void>.delayed(
    const Duration(seconds: 30),
    () => web.URL.revokeObjectURL(url),
  );
}
