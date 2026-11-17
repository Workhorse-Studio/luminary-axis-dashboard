part of axis_dashboard;

/// Invoice emails are sent by the server: the dashboard submits what the
/// admin confirmed as a mail job, and the job's report shows its progress.

const String invoiceServerBaseUrl =
    'https://axis-server-850501828016.asia-southeast1.run.app';

enum InvoiceMailJobKind { student, teacher }

/// The invoice logo and fonts, loaded once.
Future<doc.InvoiceRenderAssets>? _invoiceRenderAssets;

Future<doc.InvoiceRenderAssets> loadDashboardInvoiceRenderAssets() =>
    _invoiceRenderAssets ??= () async {
      Future<Uint8List> asset(String name) async => (await rootBundle.load(
        'packages/axis_invoice_document/assets/$name',
      )).buffer.asUint8List();
      return doc.InvoiceRenderAssets(
        logoPng: await asset(doc.InvoiceRenderAssets.logoFileName),
        regularFont: await asset(doc.InvoiceRenderAssets.regularFontFileName),
        mediumFont: await asset(doc.InvoiceRenderAssets.mediumFontFileName),
        boldFont: await asset(doc.InvoiceRenderAssets.boldFontFileName),
      );
    }();

/// The invoice as it would be emailed now: an unsent invoice gets the due
/// date its first send would give it.
JSON invoiceAsEmailedNow(JSON invoice, {DateTime? now}) =>
    doc.InvoiceSendState.fromJson(invoice).issued
    ? invoice
    : <String, Object?>{
        ...invoice,
        'dueDateFormatted': doc.invoiceDueDateForFirstSend(
          now ?? DateTime.now(),
        ),
      };

/// Draws an invoice exactly as the server would email it now.
Future<Uint8List> renderStoredInvoicePdf({
  required JSON invoice,
  JSON? teacher,
}) async {
  invoice = invoiceAsEmailedNow(invoice);
  final document = teacher == null
      ? doc.StudentInvoiceDocument.fromJson(invoice)
      : doc.TeacherInvoiceDocument.fromJson(invoice, teacher: teacher);
  return doc.renderInvoicePdf(
    document,
    await loadDashboardInvoiceRenderAssets(),
  );
}

/// Opens [bytes] in a new browser tab.
void openPdfInNewTab(Uint8List bytes) {
  final blob = web.Blob(
    <JSAny>[bytes.toJS].toJS,
    web.BlobPropertyBag(type: 'application/pdf'),
  );
  final url = web.URL.createObjectURL(blob);
  web.window.open(url, '_blank');
}

/// One invoice for a mail job, fingerprinted from the stored documents.
class InvoiceMailDraft {
  const InvoiceMailDraft({
    required this.invoiceId,
    required this.recipientId,
    required this.recipientEmail,
    required this.amount,
    required this.contentHash,
    this.note,
    this.monthId,
    this.resend = false,
  });

  final String invoiceId;
  final String recipientId;
  final String recipientEmail;
  final double amount;
  final String contentHash;
  final String? note;
  final String? monthId;
  final bool resend;

  JSON toJson() => <String, Object?>{
    'invoiceId': invoiceId,
    'recipientId': recipientId,
    'recipientEmail': recipientEmail,
    'amount': amount,
    'contentHash': contentHash,
    'note': ?note,
    'monthId': ?monthId,
    if (resend) 'resend': true,
  };
}

/// Who and what to send, before it is checked.
class InvoiceMailTarget {
  const InvoiceMailTarget({
    required this.invoiceId,
    required this.recipientId,
    this.monthId,
  });

  final String invoiceId;
  final String recipientId;
  final String? monthId;
}

/// Reads [target]'s invoice and recipient afresh and fingerprints them the
/// way the server will. Returns a draft, or why the invoice cannot go.
Future<({InvoiceMailDraft? draft, String? problem})> draftInvoiceMail(
  InvoiceMailJobKind kind,
  InvoiceMailTarget target, {
  String? note,
  bool resend = false,
}) async {
  final invoiceSnapshot = await firestore
      .collection('global')
      .doc('archives')
      .collection('invoices')
      .doc(target.invoiceId)
      .get();
  final recipientSnapshot = await firestore
      .collection('users')
      .doc(target.recipientId)
      .get();
  final invoice = invoiceSnapshot.data();
  final recipient = recipientSnapshot.data();
  if (invoice == null)
    return (draft: null, problem: 'the invoice no longer exists');
  if (recipient == null)
    return (draft: null, problem: 'the recipient no longer exists');
  final email = recipient['email'];
  if (email is! String || !doc.isValidInvoiceEmail(email)) {
    return (draft: null, problem: 'the recipient has no valid email address');
  }
  try {
    final document = kind == InvoiceMailJobKind.student
        ? doc.StudentInvoiceDocument.fromJson(invoice)
        : doc.TeacherInvoiceDocument.fromJson(invoice, teacher: recipient);
    return (
      draft: InvoiceMailDraft(
        invoiceId: target.invoiceId,
        recipientId: target.recipientId,
        recipientEmail: email.trim(),
        amount: document.total,
        contentHash: doc.invoiceContentHash(
          document,
          state: doc.InvoiceSendState.fromJson(invoice),
          recipientEmail: email,
        ),
        note: note,
        monthId: target.monthId,
        resend: resend,
      ),
      problem: null,
    );
  } on doc.InvoiceFormatException catch (error) {
    return (
      draft: null,
      problem: 'the invoice could not be read: ${error.message}',
    );
  }
}

final Random _mailJobRandom = Random.secure();

String newInvoiceMailJobId() {
  const characters =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  return String.fromCharCodes(
    Iterable<int>.generate(
      20,
      (_) => characters.codeUnitAt(_mailJobRandom.nextInt(characters.length)),
    ),
  );
}

/// The server's answer to a mail job request.
class InvoiceMailJobResponse {
  const InvoiceMailJobResponse({
    required this.ok,
    required this.statusCode,
    this.body,
    this.errorCode,
    this.errorMessage,
    this.errorDetails,
  });

  final bool ok;
  final int statusCode;
  final JSON? body;
  final String? errorCode;
  final String? errorMessage;
  final Object? errorDetails;
}

/// Calls `/api/invoice-mail-jobs[path]` as the signed-in admin.
Future<InvoiceMailJobResponse> callInvoiceMailJobApi(
  String path, {
  JSON body = const <String, Object?>{},
}) async {
  final idToken = await auth.currentUser?.getIdToken();
  if (idToken == null || idToken.isEmpty) {
    return const InvoiceMailJobResponse(
      ok: false,
      statusCode: 401,
      errorCode: 'unauthenticated',
      errorMessage: 'Please sign in again.',
    );
  }
  try {
    final response = await makeRequest(
      url: '$invoiceServerBaseUrl/api/invoice-mail-jobs$path',
      body: jsonEncode(body).toJS,
      headers: <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $idToken',
      },
      requestTimeout: const Duration(minutes: 3),
    );
    final error = response.body?['error'];
    return InvoiceMailJobResponse(
      ok: response.ok && response.body?['ok'] == true,
      statusCode: response.statusCode,
      body: response.body,
      errorCode: error is Map ? error['code']?.toString() : null,
      errorMessage: error is Map
          ? error['message']?.toString()
          : response.ok
          ? null
          : 'The server answered ${response.statusCode}.',
      errorDetails: error is Map ? error['details'] : null,
    );
  } catch (error) {
    return InvoiceMailJobResponse(
      ok: false,
      statusCode: 0,
      errorCode: 'network',
      errorMessage: 'The server could not be reached: $error',
    );
  }
}
