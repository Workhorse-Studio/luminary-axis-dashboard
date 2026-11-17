part of axis_dashboard;

enum InvoiceStatus {
  pendingBilling('Pending Billing'),
  pendingPayment('Pending Payment'),
  pendingLatePayment('Pending Late Payment'),
  paymentReceived('Payment Received'),

  /// Retained so the term slot stays filled and no replacement is generated,
  /// but excluded from financial metrics and never mailed out.
  archived('Archived');

  final String label;

  const InvoiceStatus(this.label);

  /// Whether the invoice is set aside: ignored by billing, metrics and mail.
  bool get isArchived => this == InvoiceStatus.archived;

  static InvoiceStatus fromJson(String val) => switch (val) {
    'pendingBilling' => pendingBilling,
    'pendingPayment' => pendingPayment,
    'paymentReceived' => paymentReceived,
    'pendingLatePayment' => pendingLatePayment,
    'archived' => archived,
    String _ => throw Exception(
      'Could not parse InvoiceStatus from expression "$val"',
    ),
  };
}
