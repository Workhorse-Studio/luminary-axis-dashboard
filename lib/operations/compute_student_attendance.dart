part of axis_dashboard;

/// Picks the classes billed at the discounted rate.
///
/// [fullRateSlots] is how many of [sessionCounts] may still bill at the full
/// rate; subjects already billed at full rate elsewhere in the term use up
/// the rest of the student's two full-rate slots.
Set<String> discountedClassIdsForInvoice({
  required Map<String, int> sessionCounts,
  Iterable<String> establishedOrder = const <String>[],
  int fullRateSlots = 2,
}) {
  final discountSlots = max(
    0,
    sessionCounts.length - max(0, fullRateSlots).toInt(),
  );
  if (discountSlots == 0) return const <String>{};

  final establishedIndexes = <String, int>{
    for (final entry in establishedOrder.indexed) entry.$2: entry.$1,
  };
  final candidates = sessionCounts.entries
      .where((entry) => entry.value > 0)
      .toList(growable: false);
  candidates.sort((left, right) {
    final quantityComparison = left.value.compareTo(right.value);
    if (quantityComparison != 0) return quantityComparison;

    // In a quantity tie, keep an already-established invoice choice stable.
    // Later lines win because the old policy placed discounted subjects after
    // the two full-rate subjects.
    final leftId = left.key;
    final rightId = right.key;
    final leftEstablishedIndex = establishedIndexes[leftId];
    final rightEstablishedIndex = establishedIndexes[rightId];
    if (leftEstablishedIndex != null && rightEstablishedIndex != null) {
      final indexComparison = rightEstablishedIndex.compareTo(
        leftEstablishedIndex,
      );
      if (indexComparison != 0) return indexComparison;
    } else if (leftEstablishedIndex != null) {
      return -1;
    } else if (rightEstablishedIndex != null) {
      return 1;
    }
    return leftId.compareTo(rightId);
  });
  return candidates.take(discountSlots).map((entry) => entry.key).toSet();
}

/// The class lines the term's open (unsent) invoice should carry.
///
/// Sessions already billed on the term's sent invoices are subtracted from
/// [allocatedSessions], so only the remainder is billed. Pricing counts every
/// subject the student takes in the term: a subject already billed keeps the
/// rate it was billed at, and a new subject only bills at the full rate while
/// fewer than two subjects in the term have. So a third subject added after
/// a two-subject invoice was sent bills at the discounted rate on its own
/// invoice.
List<InvoiceEntry> openTermInvoiceEntries({
  required Map<String, int> allocatedSessions,
  required Map<String, String> classNames,
  required StudentLevel level,
  Iterable<InvoiceEntry> issuedEntries = const <InvoiceEntry>[],
  Iterable<InvoiceEntry> openEntries = const <InvoiceEntry>[],
}) {
  final fullRate = level.sessionRateForClassIndex(0);
  final discountedRate = level.sessionRateForClassIndex(2);

  final issuedSessions = <String, int>{};
  final issuedAtFullRate = <String>{};
  for (final entry in issuedEntries) {
    if (entry.desc == StudentAttendanceStore.registrationFeeDescription) {
      continue;
    }
    issuedSessions[entry.desc] = (issuedSessions[entry.desc] ?? 0) + entry.qty;
    if (entry.rate >= fullRate) issuedAtFullRate.add(entry.desc);
  }

  final newSubjects = <String, int>{
    for (final entry in allocatedSessions.entries)
      if (entry.value > 0 && !issuedSessions.containsKey(classNames[entry.key]))
        entry.key: entry.value,
  };
  final classIdsByDescription = <String, String>{
    for (final classId in allocatedSessions.keys) classNames[classId]!: classId,
  };
  final discountedClassIds = discountedClassIdsForInvoice(
    sessionCounts: newSubjects,
    establishedOrder: openEntries
        .map((entry) => classIdsByDescription[entry.desc])
        .whereType<String>(),
    fullRateSlots: 2 - issuedAtFullRate.length,
  );

  final entries = <InvoiceEntry>[];
  for (final MapEntry(key: classId, value: allocated)
      in allocatedSessions.entries) {
    final desc = classNames[classId]!;
    final sessionCount = allocated - (issuedSessions[desc] ?? 0);
    if (sessionCount <= 0) continue;
    final rate = issuedSessions.containsKey(desc)
        ? (issuedAtFullRate.contains(desc) ? fullRate : discountedRate)
        : (discountedClassIds.contains(classId) ? discountedRate : fullRate);
    entries.add((
      desc: desc,
      rate: rate,
      qty: sessionCount,
      amt: rate * sessionCount,
    ));
  }
  return entries;
}

class StudentAttendanceStore {
  static const String registrationFeeDescription = 'Registration Fee';
  static const double registrationFeeAmount = 50;

  static bool containsRegistrationFee(Iterable<InvoiceEntry> entries) =>
      entries.any((entry) => entry.desc == registrationFeeDescription);

  /// Whether reconciliation must leave an existing invoice exactly as it is.
  ///
  /// An archived invoice keeps its term slot, so no replacement is generated
  /// for that student and term, and its entries, amount and status are never
  /// rewritten or unlinked.
  static bool preservesExistingInvoice(StudentInvoiceData? existing) =>
      existing != null && existing.invoiceStatus.isArchived;

  static bool invoicePayloadMatches(
    StudentInvoiceData a,
    StudentInvoiceData b,
  ) {
    if (a.amtPayable != b.amtPayable) return false;
    if (a.entries.length != b.entries.length) return false;
    for (int i = 0; i < a.entries.length; i++) {
      final x = a.entries[i], y = b.entries[i];
      if (x.desc != y.desc ||
          x.qty != y.qty ||
          x.rate != y.rate ||
          x.amt != y.amt) {
        return false;
      }
    }
    return a.studentName == b.studentName &&
        a.parentName == b.parentName &&
        a.terms == b.terms;
  }

  /// [ { studentId: { classId: sessionsAttended } } ], with array indexed by term num
  final List<Map<String, Map<String, int>>> sessionsPerTerm = [];

  /// [ { studentId: [ InvoiceData ] } ], with array indexed by term num.
  /// A student's invoices for a term are listed primary first.
  final List<Map<String, List<StudentInvoiceData>>> invoicesData = [];

  /// [ { studentId: { classId: [ attendedDate / null ] } } ]
  final List<Map<String, Map<String, List<String?>>>> termReports = [];

  final List<Map<String, bool>> hasInvoice = [];
  DateTime? lastRunTs;

  bool _hasInit = false;

  void markStale() => _hasInit = false;

  Future<void> ensureInit({
    required GlobalState globalState,
    required GenericCache<DocumentSnapshot<JSON>> classesCache,
    required GenericCache<DocumentSnapshot<JSON>> studentCache,
  }) async {
    if (_hasInit) {
      return;
    } else {
      await classesCache.initAll(collection: firestore.collection('classes'));
      await studentCache.initAll(
        query: firestore
            .collection('users')
            .where('role', isEqualTo: 'student'),
      );
      await run(
        classesCache: classesCache,
        studentCache: studentCache,
        globalState: globalState,
        persistChanges: false,
      );
    }
  }

  Future<void> loadExistingInvoices({
    required GlobalState globalState,
    required GenericCache<DocumentSnapshot<JSON>> studentCache,
    Map<String, DocumentSnapshot<JSON>>? invoiceDocuments,
  }) async {
    invoicesData
      ..clear()
      ..addAll(
        List<Map<String, List<StudentInvoiceData>>>.generate(
          globalState.terms.length,
          (_) => <String, List<StudentInvoiceData>>{},
        ),
      );

    for (final studentEntry in studentCache.registry.entries) {
      final student = StudentData.fromJson(studentEntry.value.data()!);
      for (
        var termIndex = 0;
        termIndex < globalState.terms.length;
        termIndex++
      ) {
        for (final invoiceId in student.invoiceIdsForTerm(
          termIndex,
          globalState.terms[termIndex].termName,
        )) {
          final document =
              invoiceDocuments?[invoiceId] ??
              await _invoices.doc(invoiceId).get();
          if (document.exists && document.data() != null) {
            invoicesData[termIndex]
                .putIfAbsent(studentEntry.key, () => <StudentInvoiceData>[])
                .add(StudentInvoiceData.fromJson(document.data()!));
          }
        }
      }
    }
  }

  CollectionReference<JSON> get _invoices =>
      firestore.collection('global').doc('archives').collection('invoices');

  Future<int> run({
    required GlobalState globalState,
    required GenericCache<DocumentSnapshot<JSON>> classesCache,
    required GenericCache<DocumentSnapshot<JSON>> studentCache,
    Duration? reuseFrom,
    bool persistChanges = true,
  }) async {
    if (reuseFrom != null &&
        lastRunTs != null &&
        DateTime.now().difference(lastRunTs!) < reuseFrom) {
      return 0;
    } else {
      sessionsPerTerm.clear();
      termReports.clear();
      invoicesData.clear();
      hasInvoice.clear();
      for (int i = 0; i < globalState.terms.length; i++) {
        sessionsPerTerm.add(<String, Map<String, int>>{});
        termReports.add(<String, Map<String, List<String?>>>{});
        hasInvoice.add(<String, bool>{});
      }
    }

    int numUpdated = 0;

    final allocationsByTerm = <String, TermAllocation>{};
    for (final term in globalState.terms) {
      final doc = await firestore
          .collection('global')
          .doc('state')
          .collection('allocations')
          .doc(term.termName)
          .get();
      if (doc.exists && doc.data() != null) {
        allocationsByTerm[term.termName] = TermAllocation.fromJson(doc.data()!);
      } else {
        allocationsByTerm[term.termName] = TermAllocation(sessions: {});
      }
    }

    for (final clEntry in classesCache.registry.entries) {
      for (final attDay in ClassData.fromJson(
        clEntry.value.data()!,
      ).attendance.entries) {
        final int t = monthKeyToTermIndex(globalState, attDay.key);

        for (final e in attDay.value.entries) {
          termReports.ensureLength(
            t,
            map: <String, Map<String, List<String?>>>{},
          );
          termReports[t].ensureKey(e.key, map: <String, List<String?>>{});
          termReports[t][e.key]!.ensureKey(clEntry.key, list: <String?>[]);

          if (e.value.isPresent) {
            sessionsPerTerm.ensureLength(t, map: <String, Map<String, int>>{});
            sessionsPerTerm[t].ensureKey(e.key, map: <String, int>{});

            sessionsPerTerm[t][e.key]![clEntry.key] =
                sessionsPerTerm[t][e.key]!.accessOrElse(
                  clEntry.key,
                  orElse: 0,
                ) +
                1;
            final dateParts = attendanceBaseDateKey(attDay.key).split('-');
            termReports[t][e.key]![clEntry.key]!.add(
              '${dateParts[0]}-${dateParts[1]} ${attendanceSessionLabel(attDay.key)}',
            );
          } else {
            termReports[t][e.key]![clEntry.key]!.add('X');
          }
        }
      }
    }
    for (int t = 0; t < sessionsPerTerm.length; t++) {
      final Map<String, List<StudentInvoiceData>> currentTermInvoices = {};
      for (final studentEntry in studentCache.registry.entries) {
        final studentId = studentEntry.key;
        final sd = StudentData.fromJson(studentEntry.value.data()!);
        final isCompletelyWithdrawn = isStudentCompletelyWithdrawn(
          studentId,
          sd,
          classesCache,
        );

        final termName = globalState.terms[t].termName;
        final termAllocations = allocationsByTerm[termName]!;

        final Map<String, int> relevantClasses = {};
        for (final clEntry in classesCache.registry.entries) {
          final classId = clEntry.key;

          // Billing follows the allocation alone, never attendance. An
          // unallocated student (no entry, or -1) is not billed.
          final int sessionCount =
              termAllocations.sessions[classId]?[studentId] ?? 0;

          // Only allocated sessions are billed. An enrolment with no sessions
          // must not add a $0 line, create a $0 invoice, or take up one of
          // the full-rate subject slots used by the multi-subject discount.
          if (sessionCount > 0) relevantClasses[classId] = sessionCount;
        }

        final linkedInvoices =
            <({DocumentSnapshot<JSON> document, StudentInvoiceData data})>[];
        for (final invoiceId in sd.invoiceIdsForTerm(t, termName)) {
          final document = await _invoices.doc(invoiceId).get();
          if (document.exists && document.data() != null) {
            linkedInvoices.add((
              document: document,
              data: StudentInvoiceData.fromJson(document.data()!),
            ));
          }
        }
        // An archived invoice keeps its term slot so no replacement is
        // generated, and is never rewritten or unlinked by reconciliation.
        // Neither is one an admin has edited by hand.
        if (linkedInvoices.any(
          (invoice) =>
              preservesExistingInvoice(invoice.data) ||
              invoiceWasManuallyEdited(invoice.document.data()),
        )) {
          currentTermInvoices[studentId] = [
            for (final invoice in linkedInvoices) invoice.data,
          ];
          continue;
        }

        // Sent invoices are accounting records and are never rewritten.
        // Sessions they do not cover are billed on the one unsent invoice,
        // which is created as a supplemental invoice when every linked
        // invoice has been sent.
        final issuedInvoices = linkedInvoices
            .where((invoice) => invoiceIsIssued(invoice.document.data()!))
            .toList();
        final unsentInvoices = linkedInvoices
            .where((invoice) => !invoiceIsIssued(invoice.document.data()!))
            .toList();
        final openInvoice = unsentInvoices.firstOrNull;
        final existingInvoice = openInvoice?.document;
        final existingInvoiceData = openInvoice?.data;
        final issuedEntries = [
          for (final invoice in issuedInvoices) ...invoice.data.entries,
        ];
        final keptInvoices = [
          for (final invoice in issuedInvoices) invoice.data,
        ];

        // A second unsent invoice for the term would bill the same sessions
        // twice, so only the first one stays.
        for (final duplicate in unsentInvoices.skip(1)) {
          numUpdated++;
          if (persistChanges) {
            await _unlinkStudentInvoice(
              studentId: studentId,
              termIndex: t,
              termName: termName,
              invoice: duplicate.document,
            );
          }
        }

        final registrationFeeTermIndex = sd.onboardedAt == null
            ? null
            : timestampToTermIndex(globalState, sd.onboardedAt!);
        final shouldChargeRegistrationFee =
            registrationFeeTermIndex == t &&
            !containsRegistrationFee(issuedEntries);
        final shouldRetainRegistrationFee =
            sd.onboardedAt == null &&
            existingInvoiceData != null &&
            containsRegistrationFee(existingInvoiceData.entries);
        if (relevantClasses.isEmpty &&
            linkedInvoices.isEmpty &&
            !shouldChargeRegistrationFee) {
          continue;
        }

        final List<InvoiceEntry> entries = isCompletelyWithdrawn
            ? existingInvoiceData?.entries
                      .where(
                        (entry) => entry.desc != registrationFeeDescription,
                      )
                      .toList() ??
                  <InvoiceEntry>[]
            : openTermInvoiceEntries(
                allocatedSessions: relevantClasses,
                classNames: {
                  for (final classId in relevantClasses.keys)
                    classId: ClassData.fromJson(
                      (await classesCache.get(classId)).data()!,
                    ).name,
                },
                level: sd.level ?? StudentLevel.jc1,
                issuedEntries: issuedEntries,
                openEntries:
                    existingInvoiceData?.entries ?? const <InvoiceEntry>[],
              );

        if (shouldChargeRegistrationFee || shouldRetainRegistrationFee) {
          entries.add((
            desc: registrationFeeDescription,
            rate: registrationFeeAmount,
            qty: 1,
            amt: registrationFeeAmount,
          ));
        }

        if (entries.isEmpty) {
          if (keptInvoices.isNotEmpty) {
            currentTermInvoices[studentId] = keptInvoices;
          }
          if (existingInvoice != null) {
            numUpdated++;
            if (persistChanges) {
              await _unlinkStudentInvoice(
                studentId: studentId,
                termIndex: t,
                termName: termName,
                invoice: existingInvoice,
              );
            }
          }
          continue;
        }

        /// Save or Update
        final docRef =
            existingInvoice?.reference ??
            await newInvoiceDocumentReference(_invoices);
        final generatedAt = DateTime.now();
        final candidate = StudentInvoiceData(
          invoiceDateFormatted:
              existingInvoiceData?.invoiceDateFormatted ??
              generatedAt.toTimestampStringShort(),
          address: sd.address,
          amtPayable: entries.fold((0), (a, b) => a + b.amt),
          remarks: existingInvoiceData?.remarks ?? '',
          dueDateFormatted:
              existingInvoiceData?.dueDateFormatted ??
              generatedAt.add(const Duration(days: 7)).toTimestampStringShort(),
          entries: entries,
          invoiceStatus:
              existingInvoiceData?.invoiceStatus ??
              InvoiceStatus.pendingBilling,
          invoiceId: docRef.id,
          parentName: sd.parentName,
          studentName: sd.name,
          terms: termName,
          lifecycle:
              existingInvoiceData?.lifecycle ??
              InvoiceLifecycle.generated(
                status: InvoiceStatus.pendingBilling,
                isManual: false,
                generatedAt: generatedAt,
              ),
        );

        final includesRegistrationFee = containsRegistrationFee(entries);
        if (existingInvoiceData != null &&
            invoicePayloadMatches(existingInvoiceData, candidate)) {
          if (persistChanges &&
              includesRegistrationFee &&
              !sd.registrationFeeInvoiced) {
            await firestore.collection('users').doc(studentId).update({
              'registrationFeeInvoiced': true,
            });
            await studentCache.get(studentId, bypassCache: true);
          }
          currentTermInvoices[studentId] = [
            ...keptInvoices,
            existingInvoiceData,
          ];
          continue;
        }

        numUpdated++;

        currentTermInvoices[studentId] = [...keptInvoices, candidate];
        if (persistChanges) {
          await docRef.set(<String, Object?>{
            ...candidate.toJson(),
            'studentId': studentId,
          });
          if (existingInvoiceData == null) {
            await _linkStudentInvoice(
              studentId: studentId,
              termIndex: t,
              termName: termName,
              invoiceId: docRef.id,
              includesRegistrationFee: includesRegistrationFee,
            );
          } else if (includesRegistrationFee && !sd.registrationFeeInvoiced) {
            await firestore.collection('users').doc(studentId).update({
              'registrationFeeInvoiced': true,
            });
          }
          await studentCache.get(studentId, bypassCache: true);
        }
      }
      invoicesData.add(currentTermInvoices);
    }

    if (!_hasInit) _hasInit = true;
    lastRunTs = DateTime.now();
    return numUpdated;
  }

  /// Links a new invoice to the term: as the primary invoice when the term
  /// has none, otherwise as a supplemental invoice.
  Future<void> _linkStudentInvoice({
    required String studentId,
    required int termIndex,
    required String termName,
    required String invoiceId,
    required bool includesRegistrationFee,
  }) async {
    final studentReference = firestore.collection('users').doc(studentId);
    await firestore.runTransaction((transaction) async {
      final currentDocument = await transaction.get(studentReference);
      final current = StudentData.fromJson(currentDocument.data()!);
      final hasPrimary =
          termIndex < current.invoiceIds.length &&
          current.invoiceIds[termIndex] != null;
      transaction.update(studentReference, <Object, Object?>{
        if (hasPrimary)
          FieldPath(['supplementalInvoiceIds', termName]): [
            ...?current.supplementalInvoiceIds[termName],
            invoiceId,
          ]
        else
          'invoiceIds': List<String?>.from(current.invoiceIds)
            ..ensureLength(termIndex, map: null)
            ..[termIndex] = invoiceId,
        if (includesRegistrationFee) 'registrationFeeInvoiced': true,
      });
    });
  }

  /// Removes an unsent invoice from the term. A supplemental draft is
  /// deleted so it cannot be sent once nothing links it; a primary invoice
  /// is only unlinked, as before, and stays archived for audit.
  Future<void> _unlinkStudentInvoice({
    required String studentId,
    required int termIndex,
    required String termName,
    required DocumentSnapshot<JSON> invoice,
  }) async {
    final studentReference = firestore.collection('users').doc(studentId);
    var deleteInvoice = false;
    await firestore.runTransaction((transaction) async {
      final currentDocument = await transaction.get(studentReference);
      final current = StudentData.fromJson(currentDocument.data()!);
      final updates = <Object, Object?>{};
      if (termIndex < current.invoiceIds.length &&
          current.invoiceIds[termIndex] == invoice.id) {
        updates['invoiceIds'] = List<String?>.from(current.invoiceIds)
          ..[termIndex] = null;
      }
      final supplemental = current.supplementalInvoiceIds[termName];
      if (supplemental != null && supplemental.contains(invoice.id)) {
        final remaining = [...supplemental]..remove(invoice.id);
        updates[FieldPath(['supplementalInvoiceIds', termName])] =
            remaining.isEmpty ? FieldValue.delete() : remaining;
        deleteInvoice =
            StudentInvoiceData.fromJson(invoice.data()!).invoiceStatus ==
            InvoiceStatus.pendingBilling;
      }
      if (updates.isNotEmpty) transaction.update(studentReference, updates);
    });
    if (deleteInvoice) await invoice.reference.delete();
  }
}

extension ListUtilsMap<T> on List<T> {
  void ensureLength(int l, {required T map}) {
    while (length <= l) {
      add(map);
    }
  }
}

extension MapUtilsAny<T> on Map<String, T> {
  T accessOrElse(
    String key, {
    required T orElse,
  }) {
    return containsKey(key) ? this[key]! : this[key] = orElse;
  }
}

extension MapUtilsMap<T> on Map<String, T> {
  void ensureKey(String key, {required T map}) =>
      containsKey(key) ? null : this[key] = map;
}

extension MapUtilsList<T> on Map<String, List<T>> {
  void ensureKey(String key, {required List<T> list}) =>
      containsKey(key) ? null : this[key] = list;
}
