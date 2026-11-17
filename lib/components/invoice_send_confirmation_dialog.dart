part of axis_dashboard;

/// One invoice listed in [InvoiceSendConfirmationDialog].
class InvoiceSendItem {
  const InvoiceSendItem({
    required this.invoiceId,
    required this.recipientName,
    required this.recipientEmail,
    required this.amount,
    this.problem,
  });

  final String invoiceId;
  final String recipientName;
  final String recipientEmail;
  final double amount;

  /// Why this invoice cannot be sent. Such invoices are listed but not sent.
  final String? problem;

  bool get sendable => problem == null;
}

/// The admin's go-ahead from [InvoiceSendConfirmationDialog].
class InvoiceSendDecision {
  const InvoiceSendDecision({this.message});

  /// An additional message for the email body, if one was written.
  final String? message;
}

/// Lists exactly what is about to be emailed and asks for confirmation.
///
/// Pops an [InvoiceSendDecision] only when the admin confirms and at least one
/// invoice can be sent. With [allowMessage], the admin may add a message to
/// the email body.
class InvoiceSendConfirmationDialog extends StatefulWidget {
  const InvoiceSendConfirmationDialog({
    required this.title,
    required this.items,
    this.notes = const <String>[],
    this.warnings = const <String>[],
    this.allowMessage = false,
    super.key,
  });

  final String title;
  final List<InvoiceSendItem> items;

  /// Context about what was left out of the list.
  final List<String> notes;

  /// Things the admin must read before sending, such as a resend.
  final List<String> warnings;
  final bool allowMessage;

  /// Matches the server's limit on an additional message.
  static const int maximumMessageLength = 1000;

  @override
  State<InvoiceSendConfirmationDialog> createState() =>
      _InvoiceSendConfirmationDialogState();
}

class _InvoiceSendConfirmationDialogState
    extends State<InvoiceSendConfirmationDialog> {
  final TextEditingController _message = TextEditingController();

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final items = widget.items;
    final notes = widget.notes;
    final warnings = widget.warnings;
    final sendable = items.where((item) => item.sendable).toList();
    final blocked = items.where((item) => !item.sendable).toList();
    final total = sendable.fold<double>(
      0,
      (running, item) => running + item.amount,
    );
    final currency = NumberFormat.currency(symbol: r'$');
    return AlertDialog(
      key: const ValueKey('invoice-send-confirmation'),
      backgroundColor: AxisColors.blackPurple30,
      title: Text(title, style: heading2),
      content: SizedBox(
        width: 720,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final warning in warnings)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.amber,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(warning, style: body2)),
                  ],
                ),
              ),
            Text(
              sendable.isEmpty
                  ? 'Nothing can be sent.'
                  : '${sendable.length} ${sendable.length == 1 ? 'invoice' : 'invoices'}, '
                        '${currency.format(total)} in total, will be emailed to:',
              style: body2.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: ListView(
                  key: const ValueKey('invoice-send-confirmation-list'),
                  shrinkWrap: true,
                  children: [
                    for (final item in [...sendable, ...blocked])
                      ListTile(
                        key: ValueKey('invoice-send-item-${item.invoiceId}'),
                        dense: true,
                        leading: Icon(
                          item.sendable ? Icons.mail_outline : Icons.block,
                          color: item.sendable ? null : Colors.redAccent,
                        ),
                        title: Text(
                          '${item.recipientName} · ${item.invoiceId}',
                          style: body2,
                        ),
                        subtitle: Text(
                          item.sendable
                              ? item.recipientEmail
                              : 'Will not be sent: ${item.problem}',
                          style: caption,
                        ),
                        trailing: Text(
                          currency.format(item.amount),
                          style: body2,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (widget.allowMessage && sendable.isNotEmpty) ...[
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('invoice-send-message'),
                controller: _message,
                minLines: 2,
                maxLines: 5,
                maxLength: InvoiceSendConfirmationDialog.maximumMessageLength,
                style: body2,
                decoration: axisInputDecoration(
                  hintText:
                      'Optional message, added to the email after the opening '
                      'line',
                ),
              ),
            ],
            for (final note in notes)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(note, style: caption),
              ),
          ],
        ),
      ),
      actions: [
        AxisButton.text(
          key: const ValueKey('invoice-send-cancel'),
          label: 'Cancel',
          onPressed: () => Navigator.of(context).pop(),
        ),
        AxisButton.text(
          key: const ValueKey('invoice-send-confirm'),
          label: sendable.length == 1
              ? 'Send 1 invoice'
              : 'Send ${sendable.length} invoices',
          isHighlighted: true,
          onPressed: sendable.isEmpty
              ? null
              : () => Navigator.of(context).pop(
                  InvoiceSendDecision(
                    message: _message.text.trim().isEmpty
                        ? null
                        : _message.text.trim(),
                  ),
                ),
        ),
      ],
    );
  }
}
