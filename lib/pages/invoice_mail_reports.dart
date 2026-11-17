part of axis_dashboard;

/// Reports of invoice mail jobs, read live from Firestore so they keep
/// updating while the server sends.

const String _gcpProjectId = 'luminary-axis-dashboard';

String invoiceMailItemStatusLabel(String? status) => switch (status) {
  'queued' => 'Queued',
  'preparing' => 'Preparing',
  'sending' => 'Sending',
  'sent' => 'Sent',
  'skipped' => 'Skipped',
  'failed' => 'Failed',
  'needsReview' => 'Needs review',
  'notAttempted' => 'Not sent',
  _ => status ?? 'Unknown',
};

String invoiceMailJobStatusLabel(String? status) => switch (status) {
  'queued' => 'Waiting to start',
  'running' => 'Sending',
  'paused' => 'Paused',
  'completed' => 'Finished',
  'completedWithIssues' => 'Finished with issues',
  'cancelled' => 'Cancelled',
  'failed' => 'Failed',
  _ => status ?? 'Unknown',
};

Color _statusColor(String? status) => switch (status) {
  'sent' || 'completed' => const Color(0xFF3BA776),
  'queued' || 'preparing' || 'sending' || 'running' => AxisColors.lilacPurple20,
  'skipped' || 'notAttempted' || 'cancelled' => AxisColors.blackPurple20,
  'needsReview' || 'paused' || 'completedWithIssues' => const Color(0xFFE0A030),
  _ => const Color(0xFFE05050),
};

Widget _statusChip(String label, String? status) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
  decoration: BoxDecoration(
    color: _statusColor(status).withValues(alpha: 0.18),
    borderRadius: BorderRadius.circular(12),
    border: Border.all(color: _statusColor(status)),
  ),
  child: Text(label, style: caption.copyWith(color: AxisColors.white50)),
);

String _when(Object? value) {
  final date = invoiceLifecycleDate(value);
  return date == null ? '' : DateFormat('d MMM yyyy, HH:mm').format(date);
}

Object? _jsonSafe(Object? value) => switch (value) {
  Timestamp timestamp => timestamp.toDate().toUtc().toIso8601String(),
  DateTime date => date.toUtc().toIso8601String(),
  Map<Object?, Object?> map => <String, Object?>{
    for (final entry in map.entries)
      entry.key.toString(): _jsonSafe(entry.value),
  },
  List<Object?> list => <Object?>[for (final item in list) _jsonSafe(item)],
  _ => value,
};

CollectionReference<JSON> get _mailJobs =>
    firestore.collection('invoiceMailJobs');

/// Everything needed to investigate one invoice's delivery, as indented
/// JSON: the job's state, the item, its server trace, and a link to its
/// server logs.
String buildInvoiceMailDebugInfo({
  required String jobId,
  required JSON job,
  required JSON item,
  JSON? trace,
}) {
  final invoiceId = item['invoiceId'] as String? ?? '';
  final query = Uri.encodeComponent(
    'jsonPayload.jobId="$jobId"\njsonPayload.invoiceId="$invoiceId"',
  );
  final info = <String, Object?>{
    'jobId': jobId,
    'invoiceId': invoiceId,
    'copiedAt': DateTime.now().toUtc().toIso8601String(),
    'logs':
        'https://console.cloud.google.com/logs/query;query=$query?project=$_gcpProjectId',
    'job': <String, Object?>{
      for (final key in <String>[
        'status',
        'kind',
        'period',
        'createdAt',
        'createdBy',
        'counts',
        'executions',
        'launch',
        'lastLaunchError',
        'lastError',
        'pauseReason',
        'lease',
        'heartbeatAt',
      ])
        if (job.containsKey(key)) key: job[key],
    },
    'item': item,
    'trace': trace?['events'] ?? const <Object?>[],
  };
  return const JsonEncoder.withIndent('  ').convert(_jsonSafe(info));
}

/// Shows the list of mail jobs, or opens [jobId]'s report directly.
Future<void> showInvoiceMailReports(BuildContext context, {String? jobId}) =>
    showDialog<void>(
      context: context,
      builder: (_) => InvoiceMailReportsDialog(initialJobId: jobId),
    );

class InvoiceMailReportsDialog extends StatefulWidget {
  const InvoiceMailReportsDialog({this.initialJobId, super.key});

  final String? initialJobId;

  @override
  State<InvoiceMailReportsDialog> createState() =>
      _InvoiceMailReportsDialogState();
}

class _InvoiceMailReportsDialogState extends State<InvoiceMailReportsDialog> {
  String? _jobId;

  @override
  void initState() {
    super.initState();
    _jobId = widget.initialJobId;
  }

  @override
  Widget build(BuildContext context) => Dialog(
    key: const ValueKey('invoice-mail-reports'),
    backgroundColor: AxisColors.blackPurple50,
    insetPadding: const EdgeInsets.all(24),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: const BorderSide(color: AxisColors.blackPurple20),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 900),
      child: _jobId == null
          ? _InvoiceMailJobList(onOpen: (id) => setState(() => _jobId = id))
          : InvoiceMailJobReport(
              jobId: _jobId!,
              onBack: () => setState(() => _jobId = null),
            ),
    ),
  );
}

class _InvoiceMailJobList extends StatelessWidget {
  const _InvoiceMailJobList({required this.onOpen});

  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
        child: Row(
          children: [
            Expanded(child: Text('Mail reports', style: heading2)),
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
      Expanded(
        child: StreamBuilder<QuerySnapshot<JSON>>(
          stream: _mailJobs
              .orderBy('createdAt', descending: true)
              .limit(50)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Text(
                  'Could not load mail reports: ${snapshot.error}',
                  style: body2,
                ),
              );
            }
            final jobs = snapshot.data?.docs;
            if (jobs == null)
              return const Center(child: CircularProgressIndicator());
            if (jobs.isEmpty) {
              return Center(
                child: Text(
                  'No invoices have been sent by the server yet.',
                  style: body2,
                ),
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              itemCount: jobs.length,
              separatorBuilder: (_, _) =>
                  const Divider(height: 1, color: AxisColors.blackPurple20),
              itemBuilder: (context, index) {
                final job = jobs[index].data();
                final counts =
                    (job['counts'] as Map?) ?? const <String, Object?>{};
                final createdBy = job['createdBy'] as Map?;
                return ListTile(
                  key: ValueKey('mail-job-${jobs[index].id}'),
                  onTap: () => onOpen(jobs[index].id),
                  title: Text(
                    '${job['kind'] == 'teacher' ? 'Teacher' : 'Student'} invoices · ${job['period'] ?? ''}',
                    style: body2.copyWith(color: AxisColors.white50),
                  ),
                  subtitle: Text(
                    '${_when(job['createdAt'])} · ${createdBy?['email'] ?? createdBy?['uid'] ?? ''} · '
                    '${counts['sent'] ?? 0} of ${job['plannedCount'] ?? 0} sent'
                    '${(counts['failed'] ?? 0) as num > 0 ? ' · ${counts['failed']} failed' : ''}'
                    '${(counts['needsReview'] ?? 0) as num > 0 ? ' · ${counts['needsReview']} need review' : ''}',
                    style: caption,
                  ),
                  trailing: _statusChip(
                    invoiceMailJobStatusLabel(job['status'] as String?),
                    job['status'] as String?,
                  ),
                );
              },
            );
          },
        ),
      ),
    ],
  );
}

/// One job's report: the confirmed list with each invoice's status.
class InvoiceMailJobReport extends StatefulWidget {
  const InvoiceMailJobReport({required this.jobId, this.onBack, super.key});

  final String jobId;
  final VoidCallback? onBack;

  @override
  State<InvoiceMailJobReport> createState() => _InvoiceMailJobReportState();
}

class _InvoiceMailJobReportState extends State<InvoiceMailJobReport> {
  bool _busy = false;
  String _filter = 'all';

  DocumentReference<JSON> get _job => _mailJobs.doc(widget.jobId);

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _act(
    String path, {
    JSON body = const <String, Object?>{},
    required String done,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    final response = await callInvoiceMailJobApi(path, body: body);
    if (!mounted) return;
    setState(() => _busy = false);
    if (response.ok) {
      final launchError = response.body?['launchError'];
      _toast(launchError is String ? launchError : done);
    } else {
      _toast(response.errorMessage ?? 'The request failed.');
    }
  }

  Future<bool> _confirm(String title, String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: Text(message, style: body2),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _copyDebugInfo(JSON job, JSON item) async {
    final invoiceId = item['invoiceId'] as String? ?? '';
    final trace = (await _job.collection('traces').doc(invoiceId).get()).data();
    final info = buildInvoiceMailDebugInfo(
      jobId: widget.jobId,
      job: job,
      item: item,
      trace: trace,
    );
    await Clipboard.setData(
      ClipboardData(text: info),
    );
    _toast('Debug information for $invoiceId copied.');
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<DocumentSnapshot<JSON>>(
    stream: _job.snapshots(),
    builder: (context, jobSnapshot) {
      final job = jobSnapshot.data?.data();
      if (jobSnapshot.hasError) {
        return Center(
          child: Text(
            'Could not load the report: ${jobSnapshot.error}',
            style: body2,
          ),
        );
      }
      if (job == null) {
        return jobSnapshot.connectionState == ConnectionState.waiting
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: Text('This mail job no longer exists.', style: body2),
              );
      }
      final status = job['status'] as String?;
      final counts = (job['counts'] as Map?) ?? const <String, Object?>{};
      final active =
          status == 'queued' || status == 'running' || status == 'paused';
      final lease = job['lease'] as Map?;
      final leaseExpires = invoiceLifecycleDate(lease?['expiresAt']);
      final workerAlive =
          status == 'running' &&
          leaseExpires != null &&
          leaseExpires.isAfter(DateTime.now());
      final banners = <String>[
        if (job['pauseReason'] is String) 'Paused: ${job['pauseReason']}',
        if (job['lastLaunchError'] is Map)
          'The mail worker could not be started: ${(job['lastLaunchError'] as Map)['message']}',
        if (status == 'running' && !workerAlive)
          'The mail worker has stopped responding. Resume to carry on; nothing will be sent twice.',
        if (status == 'queued' && job['launch'] == null)
          'The mail worker has not started. Resume to start it.',
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
            child: Row(
              children: [
                if (widget.onBack != null)
                  IconButton(
                    tooltip: 'All reports',
                    onPressed: widget.onBack,
                    icon: const Icon(Icons.arrow_back),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${job['kind'] == 'teacher' ? 'Teacher' : 'Student'} invoices · ${job['period'] ?? ''}',
                        style: heading2,
                      ),
                      Text(
                        'Started ${_when(job['createdAt'])} by ${(job['createdBy'] as Map?)?['email'] ?? 'an admin'}'
                        '${job['finishedAt'] == null ? '' : ' · finished ${_when(job['finishedAt'])}'}',
                        style: caption,
                      ),
                    ],
                  ),
                ),
                _statusChip(invoiceMailJobStatusLabel(status), status),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${counts['sent'] ?? 0} of ${job['plannedCount'] ?? 0} sent · '
                  '\$${((job['plannedTotal'] as num?) ?? 0).toStringAsFixed(2)} in total',
                  style: body2.copyWith(color: AxisColors.white50),
                ),
                for (final entry in <(String, String)>[
                  ('all', 'All'),
                  ('problems', 'Problems'),
                  ('pending', 'Not finished'),
                ])
                  ChoiceChip(
                    label: Text(entry.$2),
                    selected: _filter == entry.$1,
                    onSelected: (_) => setState(() => _filter = entry.$1),
                  ),
                if (active && status != 'paused' && workerAlive)
                  AxisButton.text(
                    key: const ValueKey('mail-job-cancel'),
                    icon: Icons.stop_circle_outlined,
                    label: 'Cancel',
                    onPressed: _busy
                        ? null
                        : () async {
                            if (await _confirm(
                              'Cancel sending?',
                              'The invoice being sent now will finish; the rest will not be sent.',
                              'Cancel sending',
                            )) {
                              await _act(
                                '/${widget.jobId}/cancel',
                                done: 'Stopping after the current invoice.',
                              );
                            }
                          },
                  ),
                if (active && !workerAlive) ...[
                  AxisButton.text(
                    key: const ValueKey('mail-job-resume'),
                    icon: Icons.play_arrow_outlined,
                    label: 'Resume',
                    onPressed: _busy
                        ? null
                        : () => _act(
                            '/${widget.jobId}/resume',
                            done: 'Sending resumed.',
                          ),
                  ),
                  AxisButton.text(
                    key: const ValueKey('mail-job-cancel-idle'),
                    icon: Icons.stop_circle_outlined,
                    label: 'Cancel',
                    onPressed: _busy
                        ? null
                        : () async {
                            if (await _confirm(
                              'Cancel this job?',
                              'Invoices not yet sent will not be sent.',
                              'Cancel job',
                            )) {
                              await _act(
                                '/${widget.jobId}/cancel',
                                done: 'Job cancelled.',
                              );
                            }
                          },
                  ),
                ],
              ],
            ),
          ),
          for (final banner in banners)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFE0A030).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFE0A030)),
                ),
                child: Text(
                  banner,
                  style: body2.copyWith(color: AxisColors.white50),
                ),
              ),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: StreamBuilder<QuerySnapshot<JSON>>(
              stream: _job.collection('items').orderBy('order').snapshots(),
              builder: (context, itemsSnapshot) {
                final docs = itemsSnapshot.data?.docs;
                if (itemsSnapshot.hasError) {
                  return Center(
                    child: Text(
                      'Could not load invoices: ${itemsSnapshot.error}',
                      style: body2,
                    ),
                  );
                }
                if (docs == null)
                  return const Center(child: CircularProgressIndicator());
                final items = docs.map((d) => d.data()).where((item) {
                  final itemStatus = item['status'];
                  return switch (_filter) {
                    'problems' =>
                      itemStatus == 'failed' ||
                          itemStatus == 'needsReview' ||
                          itemStatus == 'skipped' ||
                          (item['warnings'] as List?)?.isNotEmpty == true,
                    'pending' =>
                      itemStatus == 'queued' ||
                          itemStatus == 'preparing' ||
                          itemStatus == 'sending',
                    _ => true,
                  };
                }).toList();
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  itemCount: items.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: AxisColors.blackPurple20),
                  itemBuilder: (context, index) => _itemRow(job, items[index]),
                );
              },
            ),
          ),
        ],
      );
    },
  );

  Widget _itemRow(JSON job, JSON item) {
    final status = item['status'] as String?;
    final invoiceId = item['invoiceId'] as String? ?? '';
    final error = item['error'] as Map?;
    final warnings = (item['warnings'] as List?) ?? const <Object?>[];
    final details = <String>[
      if (item['reason'] is String) item['reason'] as String,
      if (error?['message'] is String) error!['message'] as String,
      for (final warning in warnings)
        if (warning is Map && warning['message'] is String)
          'Warning: ${warning['message']}',
      if ((item['attempts'] as num? ?? 0) > 1)
        'Attempted ${item['attempts']} times.',
    ];
    return Padding(
      key: ValueKey('mail-item-$invoiceId'),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.mail_outline,
                size: 18,
                color: AxisColors.blackPurple20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${item['recipientName'] ?? ''} · $invoiceId',
                      style: body2.copyWith(color: AxisColors.white50),
                    ),
                    Text(
                      '${item['recipientEmail'] ?? ''}${item['resend'] == true ? ' · resend' : ''}',
                      style: caption,
                    ),
                  ],
                ),
              ),
              Text(
                '\$${((item['amount'] as num?) ?? 0).toStringAsFixed(2)}',
                style: body2.copyWith(color: AxisColors.white50),
              ),
              const SizedBox(width: 12),
              _statusChip(invoiceMailItemStatusLabel(status), status),
            ],
          ),
          if (details.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 28, top: 6),
              child: SelectableText(
                details.join('\n'),
                style: caption.copyWith(color: AxisColors.white50),
              ),
            ),
          if (details.isNotEmpty || status == 'needsReview')
            Padding(
              padding: const EdgeInsets.only(left: 20, top: 4),
              child: Wrap(
                spacing: 4,
                children: [
                  TextButton.icon(
                    key: ValueKey('mail-item-copy-$invoiceId'),
                    onPressed: () => _copyDebugInfo(job, item),
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copy debug info'),
                  ),
                  if (status == 'needsReview') ...[
                    TextButton.icon(
                      key: ValueKey('mail-item-mark-sent-$invoiceId'),
                      onPressed: _busy
                          ? null
                          : () async {
                              if (await _confirm(
                                'Mark as sent?',
                                'Only do this after checking that ${item['recipientName']} received invoice $invoiceId. '
                                    'It will be marked Pending Payment.',
                                'Mark as sent',
                              )) {
                                await _act(
                                  '/${widget.jobId}/items/$invoiceId/resolve',
                                  body: <String, Object?>{
                                    'action': 'mark_sent',
                                  },
                                  done: '$invoiceId marked as sent.',
                                );
                              }
                            },
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text('Mark as sent'),
                    ),
                    TextButton.icon(
                      key: ValueKey('mail-item-requeue-$invoiceId'),
                      onPressed: _busy
                          ? null
                          : () async {
                              if (await _confirm(
                                'Send again?',
                                'If the first email did arrive, ${item['recipientName']} will receive invoice $invoiceId twice.',
                                'Send again',
                              )) {
                                await _act(
                                  '/${widget.jobId}/items/$invoiceId/resolve',
                                  body: <String, Object?>{'action': 'requeue'},
                                  done: '$invoiceId will be sent again.',
                                );
                              }
                            },
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Send again'),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
