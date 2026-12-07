part of axis_dashboard;

/// A column of an [AxisDataTable].
class AxisTableColumn {
  final String label;
  final double width;
  final bool numeric;

  const AxisTableColumn(this.label, {this.width = 140, this.numeric = false});
}

/// The bordered table used across the admin pages (the Billings design): a
/// toolbar of controls and a search field, then a table whose first
/// [fixedLeftColumns] columns stay put while the rest scroll sideways.
class AxisDataTable extends StatelessWidget {
  final String tableKey;
  final List<AxisTableColumn> columns;
  final int rowCount;
  final Widget Function(BuildContext context, int row, int column) cellBuilder;

  /// A cell's background (the attendance colours); none by default.
  final Color? Function(int row, int column)? cellColor;
  final String Function(int row)? rowKey;
  final int fixedLeftColumns;
  final List<Widget> toolbarControls;
  final TextEditingController? searchController;
  final ValueChanged<String>? onSearchChanged;
  final String searchHint;
  final String emptyMessage;
  final double dataRowHeight;

  const AxisDataTable({
    required this.tableKey,
    required this.columns,
    required this.rowCount,
    required this.cellBuilder,
    this.cellColor,
    this.rowKey,
    this.fixedLeftColumns = 1,
    this.toolbarControls = const <Widget>[],
    this.searchController,
    this.onSearchChanged,
    this.searchHint = 'Search',
    this.emptyMessage = 'Nothing to show.',
    this.dataRowHeight = 52,
    super.key,
  });

  static final TextStyle _headerStyle = body2.copyWith(
    fontWeight: FontWeight.w600,
  );

  /// Each column's width: as asked, but never narrower than its header
  /// (12 px padding each side, 1 px for the divider), so no header is cut off.
  List<double> _columnWidths(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    double headerWidth(String label) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: _headerStyle),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width.ceilToDouble();
      painter.dispose();
      return width;
    }

    return [
      for (final column in columns)
        max(column.width, headerWidth(column.label) + 25),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final search = searchController;
    // The border is drawn over the table, and the table clipped to the
    // rounded card: drawn underneath, a table filling the card's width hid
    // the card's right edge.
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.all(
          color: AxisColors.blackPurple20.withValues(alpha: 0.45),
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Column(
          // Stretched, so the toolbar (and its search) starts at the table's
          // left edge instead of sitting in the middle.
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (toolbarControls.isNotEmpty || search != null) ...[
              SizedBox(
                height: 76,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  child: Row(
                    key: ValueKey('$tableKey-toolbar'),
                    children: [
                      for (var i = 0; i < toolbarControls.length; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        toolbarControls[i],
                      ],
                      if (toolbarControls.isNotEmpty && search != null)
                        const SizedBox(width: 24),
                      if (search != null)
                        SizedBox(
                          width: 320,
                          height: 44,
                          child: ValueListenableBuilder<TextEditingValue>(
                            valueListenable: search,
                            builder: (context, value, _) => TextField(
                              key: ValueKey('$tableKey-search'),
                              controller: search,
                              onChanged: onSearchChanged,
                              style: body2,
                              textInputAction: TextInputAction.search,
                              decoration: axisInputDecoration(
                                hintText: searchHint,
                                prefixIcon: const Icon(Icons.search, size: 20),
                                suffixIcon: value.text.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: 'Clear search',
                                        onPressed: () {
                                          search.clear();
                                          onSearchChanged?.call('');
                                        },
                                        icon: const Icon(Icons.close, size: 20),
                                      ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Divider(
                height: 1,
                color: AxisColors.blackPurple20.withValues(alpha: 0.35),
              ),
            ],
            Expanded(
              child: rowCount == 0
                  ? Center(child: Text(emptyMessage, style: body2))
                  : LayoutBuilder(
                      builder: (context, constraints) =>
                          _buildTable(context, theme, constraints.maxWidth),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTable(BuildContext context, ThemeData theme, double available) {
    final widths = _columnWidths(context);
    final total = widths.fold<double>(0, (total, width) => total + width);
    // DataTable2 centres the scrolling columns when they are narrower than
    // the space beside the frozen ones, leaving a gap after the frozen
    // columns. An empty last column takes up the slack instead. (One pixel
    // is left over: DataTable2 needs minWidth wider than its fixed columns.)
    final filler = available.isFinite ? available - total - 1 : 0.0;
    final fillerWidth = filler >= 1 ? filler : 0.0;
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(bodySmall: body2),
      ),
      child: DataTable2(
        key: ValueKey(
          '$tableKey-${columns.map((c) => c.label).join('|')}',
        ),
        fixedLeftColumns: fixedLeftColumns,
        minWidth: total + fillerWidth + 1,
        columnSpacing: 0,
        horizontalMargin: 0,
        headingRowHeight: 48,
        dataRowHeight: dataRowHeight,
        isVerticalScrollBarVisible: true,
        isHorizontalScrollBarVisible: true,
        dividerThickness: 0.5,
        showCheckboxColumn: false,
        fixedColumnsColor: AxisColors.blackPurple50,
        border: TableBorder(
          verticalInside: BorderSide(
            color: AxisColors.blackPurple20.withValues(
              alpha: 0.3,
            ),
          ),
          horizontalInside: BorderSide(
            color: AxisColors.blackPurple20.withValues(
              alpha: 0.22,
            ),
          ),
        ),
        columns: [
          for (var i = 0; i < columns.length; i++)
            DataColumn2(
              fixedWidth: widths[i],
              numeric: columns[i].numeric,
              label: _TableHeaderCell(
                child: Text(
                  columns[i].label,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          if (fillerWidth > 0)
            DataColumn2(
              fixedWidth: fillerWidth,
              // DataTable2 widens columns under 50 px unless told.
              minWidth: fillerWidth,
              label: const SizedBox.shrink(),
            ),
        ],
        rows: [
          for (var row = 0; row < rowCount; row++)
            DataRow2(
              key: rowKey == null
                  ? null
                  : ValueKey('$tableKey-row-${rowKey!(row)}'),
              cells: [
                for (var column = 0; column < columns.length; column++)
                  DataCell(
                    ColoredBox(
                      color: cellColor?.call(row, column) ?? Colors.transparent,
                      child: _TableBodyCell(
                        child: Align(
                          alignment: columns[column].numeric
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: cellBuilder(
                            context,
                            row,
                            column,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (fillerWidth > 0) const DataCell(SizedBox.shrink()),
              ],
            ),
        ],
      ),
    );
  }
}

/// A teacher's or student's name that opens their page.
class AxisLinkText extends StatelessWidget {
  final String text;
  final VoidCallback onTap;

  const AxisLinkText({required this.text, required this.onTap, super.key});

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    child: GestureDetector(
      onTap: onTap,
      child: Text(
        text,
        overflow: TextOverflow.ellipsis,
        style: body2.copyWith(
          color: AxisColors.lilacPurple20,
          decoration: TextDecoration.underline,
          decorationColor: AxisColors.lilacPurple20,
        ),
      ),
    ),
  );
}

/// A dropdown of checkboxes for filtering a table by some values (classes).
/// Nothing ticked shows everything.
class AxisMultiSelectMenu extends StatelessWidget {
  final String menuKey;
  final String emptyLabel;
  final List<(String value, String label)> options;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  const AxisMultiSelectMenu({
    required this.menuKey,
    required this.emptyLabel,
    required this.options,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final label = selected.isEmpty
        ? emptyLabel
        : [
            for (final (value, text) in options)
              if (selected.contains(value)) text,
          ].join(', ');
    return MenuAnchor(
      style: const MenuStyle(
        side: WidgetStatePropertyAll(
          BorderSide(color: AxisColors.blackPurple20),
        ),
        backgroundColor: WidgetStatePropertyAll(AxisColors.blackPurple30),
      ),
      menuChildren: [
        for (final (value, text) in options)
          CheckboxMenuButton(
            key: ValueKey('$menuKey-option-$value'),
            value: selected.contains(value),
            closeOnActivate: false,
            style: menuEntryStyle,
            onChanged: (checked) => onChanged(
              checked == true
                  ? {...selected, value}
                  : ({...selected}..remove(value)),
            ),
            child: Text(text),
          ),
        if (selected.isNotEmpty)
          MenuItemButton(
            key: ValueKey('$menuKey-clear'),
            style: menuEntryStyle,
            leadingIcon: const Icon(Icons.close, size: 18),
            onPressed: () => onChanged(<String>{}),
            child: const Text('Clear'),
          ),
      ],
      builder: (context, controller, _) => ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 160, maxWidth: 300),
        child: OutlinedButton.icon(
          key: ValueKey(menuKey),
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
          iconAlignment: IconAlignment.end,
          icon: const Icon(Icons.arrow_drop_down),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 48),
            foregroundColor: AxisColors.lilacPurple20,
            side: BorderSide(
              color: AxisColors.blackPurple30.withValues(alpha: 0.8),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            padding: const EdgeInsets.only(left: 20, right: 12),
          ),
          label: Text(
            label,
            style: body2,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
