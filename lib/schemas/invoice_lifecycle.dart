part of axis_dashboard;

class InvoiceStatusEvent {
  const InvoiceStatusEvent({
    required this.status,
    required this.changedAt,
    required this.source,
    this.inferred = false,
  });

  final InvoiceStatus status;
  final DateTime changedAt;
  final String source;
  final bool inferred;

  factory InvoiceStatusEvent.fromJson(JSON json) => InvoiceStatusEvent(
    status: InvoiceStatus.fromJson(
      (json['status'] as String?) ?? InvoiceStatus.pendingBilling.name,
    ),
    changedAt:
        invoiceLifecycleDate(json['changedAt']) ??
        DateTime.fromMillisecondsSinceEpoch(0),
    source: (json['source'] as String?) ?? 'unknown',
    inferred: json['inferred'] == true,
  );

  JSON toJson() => <String, Object?>{
    'status': status.name,
    'changedAt': Timestamp.fromDate(changedAt),
    'source': source,
    if (inferred) 'inferred': true,
  };
}

class InvoiceLifecycle {
  const InvoiceLifecycle({
    required this.generatedAt,
    required this.statusUpdatedAt,
    required this.statusHistory,
    required this.isManual,
    this.issuedAt,
    this.lastIssuedAt,
    this.issueCount = 0,
  });

  final DateTime generatedAt;
  final DateTime? issuedAt;
  final DateTime? lastIssuedAt;
  final DateTime statusUpdatedAt;
  final List<InvoiceStatusEvent> statusHistory;
  final bool isManual;
  final int issueCount;

  factory InvoiceLifecycle.generated({
    required InvoiceStatus status,
    required bool isManual,
    DateTime? generatedAt,
    String source = 'invoice_generated',
  }) {
    final timestamp = generatedAt ?? DateTime.now();
    return InvoiceLifecycle(
      generatedAt: timestamp,
      statusUpdatedAt: timestamp,
      statusHistory: <InvoiceStatusEvent>[
        InvoiceStatusEvent(
          status: status,
          changedAt: timestamp,
          source: source,
        ),
      ],
      isManual: isManual,
    );
  }

  factory InvoiceLifecycle.fromJson(
    JSON json, {
    required InvoiceStatus fallbackStatus,
    required String fallbackFormattedDate,
    required bool fallbackIsManual,
  }) {
    final generatedAt =
        invoiceLifecycleDate(json['generatedAt']) ??
        invoiceLifecycleDate(json['invoiceDate']) ??
        parseInvoiceLifecycleFormattedDate(fallbackFormattedDate) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    final history = <InvoiceStatusEvent>[
      for (final item in (json['statusHistory'] as List?) ?? const <Object?>[])
        if (item is Map)
          InvoiceStatusEvent.fromJson(Map<String, Object?>.from(item)),
    ];
    final statusUpdatedAt =
        invoiceLifecycleDate(json['statusUpdatedAt']) ??
        (history.isEmpty ? generatedAt : history.last.changedAt);
    if (history.isEmpty) {
      history.add(
        InvoiceStatusEvent(
          status: fallbackStatus,
          changedAt: statusUpdatedAt,
          source: 'legacy_invoice_inferred',
          inferred: true,
        ),
      );
    }
    return InvoiceLifecycle(
      generatedAt: generatedAt,
      issuedAt: invoiceLifecycleDate(json['issuedAt']),
      lastIssuedAt:
          invoiceLifecycleDate(json['lastIssuedAt']) ??
          invoiceLifecycleDate(json['issuedAt']),
      statusUpdatedAt: statusUpdatedAt,
      statusHistory: List<InvoiceStatusEvent>.unmodifiable(history),
      isManual:
          json['isManual'] as bool? ??
          json['invoiceKind'] == 'manual' || fallbackIsManual,
      issueCount: (json['issueCount'] as num?)?.toInt() ?? 0,
    );
  }

  JSON toJson() => <String, Object?>{
    'generatedAt': Timestamp.fromDate(generatedAt),
    'issuedAt': issuedAt == null ? null : Timestamp.fromDate(issuedAt!),
    'lastIssuedAt': lastIssuedAt == null
        ? null
        : Timestamp.fromDate(lastIssuedAt!),
    'statusUpdatedAt': Timestamp.fromDate(statusUpdatedAt),
    'statusHistory': [for (final event in statusHistory) event.toJson()],
    'isManual': isManual,
    'invoiceKind': isManual ? 'manual' : 'periodic',
    'issueCount': issueCount,
    'schemaVersion': 4,
  };
}

DateTime? invoiceLifecycleDate(Object? value) => switch (value) {
  Timestamp timestamp => timestamp.toDate(),
  DateTime date => date,
  int milliseconds => DateTime.fromMillisecondsSinceEpoch(milliseconds),
  String text => DateTime.tryParse(text),
  _ => null,
};

DateTime? parseInvoiceLifecycleFormattedDate(String value) {
  for (final format in const <String>[
    'dd-MM-yyyy HH:mm:ss',
    'dd-MM-yyyy',
    'd-M-yyyy',
  ]) {
    try {
      return DateFormat(format).parseStrict(value.trim());
    } on FormatException {
      // Try the next legacy format.
    }
  }
  return null;
}

bool invoiceIsIssued(JSON data) =>
    invoiceLifecycleDate(data['issuedAt']) != null ||
    ((data['issueCount'] as num?)?.toInt() ?? 0) > 0;

/// Set when an admin edits a draft invoice's lines by hand.
const String invoiceManuallyEditedAtField = 'manuallyEditedAt';

/// Whether an admin has edited the invoice's lines, so reconciliation must
/// leave them as the admin left them.
bool invoiceWasManuallyEdited(JSON? data) =>
    data?[invoiceManuallyEditedAtField] != null;

Future<void> updateDraftInvoice(
  DocumentReference<JSON> invoice,
  JSON updates,
) async {
  await invoice.firestore.runTransaction((transaction) async {
    final snapshot = await transaction.get(invoice);
    if (!snapshot.exists || snapshot.data() == null) {
      throw StateError('Invoice ${invoice.id} does not exist.');
    }
    if (invoiceIsIssued(snapshot.data()!)) {
      throw StateError(
        'Issued invoice ${invoice.id} is immutable. Create an adjustment invoice instead.',
      );
    }
    transaction.update(invoice, updates);
  });
}

Future<void> transitionInvoiceStatus(
  DocumentReference<JSON> invoice,
  InvoiceStatus status, {
  required String source,
  DateTime? changedAt,
  bool markIssued = false,
  Set<InvoiceStatus>? allowedCurrentStatuses,
  String? releaseSendClaimId,
}) async {
  final timestamp = changedAt ?? DateTime.now();
  await invoice.firestore.runTransaction((transaction) async {
    final snapshot = await transaction.get(invoice);
    if (!snapshot.exists || snapshot.data() == null) {
      throw StateError('Invoice ${invoice.id} does not exist.');
    }
    final data = snapshot.data()!;
    final currentStatus = InvoiceStatus.fromJson(
      (data['invoiceStatus'] as String?) ?? InvoiceStatus.pendingBilling.name,
    );
    final targetStatus =
        allowedCurrentStatuses == null ||
            allowedCurrentStatuses.contains(currentStatus)
        ? status
        : currentStatus;
    final updates = <String, Object?>{
      'invoiceStatus': targetStatus.name,
      if (markIssued) ...<String, Object?>{
        if (data['issuedAt'] == null) 'issuedAt': Timestamp.fromDate(timestamp),
        'lastIssuedAt': Timestamp.fromDate(timestamp),
        'issueCount': FieldValue.increment(1),
      },
    };
    // Clear the send claim in the same write that issues the invoice: once
    // issued, the invoice's other fields can no longer change.
    final claim = data['sendClaim'];
    if (releaseSendClaimId != null &&
        claim is Map &&
        claim['id'] == releaseSendClaimId) {
      updates['sendClaim'] = FieldValue.delete();
    }
    if (currentStatus != targetStatus) {
      updates
        ..['statusUpdatedAt'] = Timestamp.fromDate(timestamp)
        ..['statusHistory'] = FieldValue.arrayUnion(<JSON>[
          InvoiceStatusEvent(
            status: targetStatus,
            changedAt: timestamp,
            source: source,
          ).toJson(),
        ]);
    }
    transaction.update(invoice, updates);
  });
}
