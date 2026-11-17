part of axis_dashboard;

class ConfirmationDialog extends StatefulWidget {
  final String confirmationMsg;
  const ConfirmationDialog({
    required this.confirmationMsg,
    super.key,
  });

  @override
  State<StatefulWidget> createState() => ConfirmationDialogState();
}

class ConfirmationDialogState extends State<ConfirmationDialog> {
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: min(380, MediaQuery.of(context).size.width - 32),
        height: 240,
        foregroundDecoration: dialogForegroundDecoration,
        decoration: BoxDecoration(
          color: AxisColors.blackPurple50,
        ),

        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Text(
                  widget.confirmationMsg,
                  style: body2,
                ),
                const SizedBox(height: 50),
                Row(
                  children: [
                    AxisNMButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      label: 'Cancel',
                    ),
                    const Spacer(),
                    AxisNMButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      label: 'Continue',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

DateTime resolveWithdrawalEffectiveDate(DateTime selectedDate, DateTime now) {
  return selectedDate.isSameDayAs(now) ? now : selectedDate;
}

class WithdrawalConfirmationDialog extends StatefulWidget {
  const WithdrawalConfirmationDialog({
    required this.className,
    this.clock,
    super.key,
  });

  final String className;
  final DateTime Function()? clock;

  @override
  State<WithdrawalConfirmationDialog> createState() =>
      _WithdrawalConfirmationDialogState();
}

class _WithdrawalConfirmationDialogState
    extends State<WithdrawalConfirmationDialog> {
  late DateTime effectiveDate;

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    final now = _now;
    effectiveDate = DateTime(now.year, now.month, now.day);
    super.initState();
  }

  DateTime get _resolvedEffectiveDate {
    return resolveWithdrawalEffectiveDate(effectiveDate, _now);
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: min(430, MediaQuery.of(context).size.width - 32),
        height: 330,
        foregroundDecoration: dialogForegroundDecoration,
        decoration: BoxDecoration(color: AxisColors.blackPurple50),
        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Withdraw from "${widget.className}"?',
                  style: body2,
                ),
                const SizedBox(height: 20),
                Text('Effective from', style: heading3),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey('withdrawal-effective-date'),
                  icon: const Icon(Icons.calendar_month),
                  label: Text(
                    DateFormat('d MMMM yyyy').format(effectiveDate),
                    style: body2,
                  ),
                  onPressed: () async {
                    final selected = await showDatePicker(
                      context: context,
                      initialDate: effectiveDate,
                      firstDate: DateTime(2000),
                      lastDate: _now,
                    );
                    if (selected != null && mounted) {
                      setState(() => effectiveDate = selected);
                    }
                  },
                ),
                const SizedBox(height: 12),
                Text(
                  'Existing allocations and invoices before this date remain unchanged.',
                  style: body2,
                ),
                const Spacer(),
                Row(
                  children: [
                    AxisNMButton(
                      onPressed: () => Navigator.of(context).pop<DateTime>(),
                      label: 'Cancel',
                    ),
                    const Spacer(),
                    AxisNMButton(
                      key: const ValueKey('confirm-withdrawal'),
                      onPressed: () => Navigator.of(
                        context,
                      ).pop<DateTime>(_resolvedEffectiveDate),
                      label: 'Continue',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
