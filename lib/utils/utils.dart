part of axis_dashboard;

class GenericCache<T> {
  final Map<String, T> registry = {};
  final FutureOr<T> Function(String id) operation;
  bool _hasInitAll = false;

  GenericCache(this.operation);

  Future<void> initAll({
    CollectionReference? collection,
    Query? query,
    bool force = false,
  }) async {
    if (_hasInitAll && !force) {
      return;
    }

    final res = collection != null
        ? (await collection.get()).docs
        : (await query!.get()).docs;
    if (force) registry.clear();
    for (final item in res) {
      registry[item.id] = item as T;
    }
    _hasInitAll = true;
  }

  Future<T> get(String id, {bool bypassCache = false}) async {
    if (bypassCache || !registry.containsKey(id)) {
      return registry[id] = await operation(id);
    } else {
      return registry[id]!;
    }
  }
}

Future<void> upsertCurrentTermAllocation({
  required String classId,
  required String studentId,
  required int sessionCount,
}) async {
  final gs = GlobalState.fromJson(
    (await firestore.collection('global').doc('state').get()).data()!,
  );
  await firestore
      .collection('global')
      .doc('state')
      .collection('allocations')
      .doc(gs.terms[gs.effectiveCurrentTermNum].termName)
      .set({
        classId: {studentId: sessionCount},
      }, SetOptions(merge: true));
}

const _chars = 'AaBbCcDdEeFfGgHhIiJjKkLlMmNnOoPpQqRrSsTtUuVvWwXxYyZz1234567890';
Random _rnd = Random();

const String invoiceIdCharacters = 'abcdefghijklmnopqrstuvwxyz0123456789';
final Random _invoiceIdRandom = Random.secure();

/// Generates the human-friendly identifier printed on newly created invoices.
/// A numeric value written as text by a spreadsheet import, such as
/// "81234567.0". The trailing decimal is removed; other text is kept as is.
final RegExp _spreadsheetNumberText = RegExp(r'^(\+?\d[\d\s-]*)\.0+$');

String _plainSpreadsheetText(Object? value) {
  if (value == null) return '';
  if (value is num) {
    return value == value.truncate()
        ? value.truncate().toString()
        : value.toString();
  }
  final text = value.toString().trim();
  return _spreadsheetNumberText.firstMatch(text)?.group(1)?.trim() ?? text;
}

/// Contact numbers are stored as text, never as numbers: a number loses a
/// leading "+" or zero, and spreadsheet imports turn 81234567 into
/// "81234567.0". Plain numbers also lose their spaces and dashes, so
/// "8123 4567" and "81234567" are the same number.
String normalizeContactNumber(Object? value) {
  final text = _plainSpreadsheetText(value);
  return RegExp(r'^\+?[\d\s-]+$').hasMatch(text)
      ? text.replaceAll(RegExp(r'[\s-]'), '')
      : text;
}

/// Postal codes are stored as text. A postal code that arrived as a number
/// has lost its leading zeros, so it is padded back to Singapore's six digits.
String normalizePostalCode(Object? value) {
  final text = _plainSpreadsheetText(value);
  final wasNumber = value is num || (value is String && text != value.trim());
  return wasNumber && RegExp(r'^\d{1,5}$').hasMatch(text)
      ? text.padLeft(6, '0')
      : text;
}

String generateInvoiceId({Random? random}) {
  final source = random ?? _invoiceIdRandom;
  return String.fromCharCodes(
    Iterable<int>.generate(
      6,
      (_) => invoiceIdCharacters.codeUnitAt(
        source.nextInt(invoiceIdCharacters.length),
      ),
    ),
  );
}

/// Reserves an unused six-character invoice document reference.
Future<DocumentReference<JSON>> newInvoiceDocumentReference(
  CollectionReference<JSON> invoices, {
  Random? random,
}) async {
  for (var attempt = 0; attempt < 24; attempt++) {
    final reference = invoices.doc(generateInvoiceId(random: random));
    if (!(await reference.get()).exists) return reference;
  }
  throw StateError('Could not allocate a unique invoice ID.');
}

Future<
  ({
    bool ok,
    JSON? body,
    String? armCaseId,
    int statusCode,
    String rawBody,
  })
>
makeRequest({
  String url = 'https://axis-server-850501828016.asia-southeast1.run.app/api/',
  String method = 'POST',
  required JSAny body,
  Map<String, String> headers = const {
    'Content-Type': 'application/json',
  },
  Duration requestTimeout = const Duration(minutes: 2),
}) async {
  final abortController = web.AbortController();
  var timedOut = false;
  final timeoutTimer = Timer(requestTimeout, () {
    timedOut = true;
    abortController.abort();
  });
  try {
    armClient.addBreadcrumb(
      'HTTP $method $url started',
      category: 'network',
      data: <String, dynamic>{'url': url, 'method': method},
    );
    final res = await web.window
        .fetch(
          url.toJS,
          web.RequestInit(
            method: method,
            body: body,
            headers: headers.jsify() as web.Headers,
            credentials: 'omit',
            signal: abortController.signal,
          ),
        )
        .toDart;

    final jsonBodyStr = (await res.text().toDart).toDart;
    JSON? parsedBody;
    final armCaseId = res.headers.get('x-arm-case-id');
    if (jsonBodyStr.trim().isNotEmpty) {
      parsedBody = jsonDecode(jsonBodyStr) as JSON;
    }
    armClient.addBreadcrumb(
      'HTTP $method $url completed',
      category: 'network',
      data: <String, dynamic>{
        'ok': res.ok,
        'statusCode': res.status,
        if (armCaseId case final String caseId?) 'armCaseId': caseId,
      },
    );
    return (
      ok: res.ok,
      body: parsedBody,
      armCaseId: armCaseId,
      statusCode: res.status,
      rawBody: jsonBodyStr,
    );
  } catch (error, stackTrace) {
    final reportedError = timedOut
        ? TimeoutException(
            'The server did not respond within '
            '${requestTimeout.inSeconds} seconds.',
          )
        : error;
    print('makeRequest error: $reportedError');
    armClient.addBreadcrumb(
      'HTTP $method $url threw',
      level: 'error',
      category: 'network',
    );
    Error.throwWithStackTrace(reportedError, stackTrace);
  } finally {
    timeoutTimer.cancel();
  }
}

Never throwArmResponseFailure({
  required int statusCode,
  JSON? body,
  String rawBody = '',
  String? armCaseId,
}) {
  if (armCaseId != null && armCaseId.isNotEmpty) {
    throw ArmLinkedServerFailure(
      caseId: armCaseId,
      statusCode: statusCode,
      body: body,
      rawBody: rawBody,
    );
  }
  throw buildArmResponseFailure(
    statusCode: statusCode,
    body: body,
    rawBody: rawBody,
  );
}

Object buildArmResponseFailure({
  required int statusCode,
  JSON? body,
  String rawBody = '',
}) {
  if (body != null) {
    if (body['exception'] case final Object exception?) {
      return exception;
    }
    if (body['error'] case final Object error?) {
      return error;
    }
    return <String, Object?>{
      'statusCode': statusCode,
      'body': body,
    };
  }

  final trimmedBody = rawBody.trim();
  if (trimmedBody.isNotEmpty) {
    final parsedBody = tryDecodeJsonObject(trimmedBody);
    if (parsedBody != null) {
      return buildArmResponseFailure(statusCode: statusCode, body: parsedBody);
    }
    return trimmedBody;
  }

  return <String, Object?>{'statusCode': statusCode};
}

JSON? tryDecodeJsonObject(String rawBody) {
  try {
    final decoded = jsonDecode(rawBody);
    if (decoded is Map<String, dynamic>) {
      return decoded.cast<String, Object?>();
    }
  } catch (_) {}
  return null;
}

String generateId() => String.fromCharCodes(
  Iterable.generate(
    16,
    (_) => _chars.codeUnitAt(
      _rnd.nextInt(_chars.length),
    ),
  ),
);

const String attendanceSessionDelimiter = '__s';

String attendanceBaseDateKey(String attendanceKey) {
  final int i = attendanceKey.indexOf(attendanceSessionDelimiter);
  return i >= 0 ? attendanceKey.substring(0, i) : attendanceKey;
}

DateTime attendanceKeyToDateTime(String attendanceKey) {
  final chunks = attendanceBaseDateKey(attendanceKey).split('-');
  if (chunks.length != 3) {
    throw Exception('Invalid attendance key "$attendanceKey"');
  }
  return DateTime(
    int.parse(chunks[2]),
    int.parse(chunks[1]),
    int.parse(chunks[0]),
  );
}

int attendanceSessionNumber(String attendanceKey) {
  final int i = attendanceKey.indexOf(attendanceSessionDelimiter);
  if (i < 0) return 1;
  return int.tryParse(
        attendanceKey.substring(i + attendanceSessionDelimiter.length),
      ) ??
      1;
}

String attendanceSessionLabel(String attendanceKey) =>
    'S${attendanceSessionNumber(attendanceKey)}';

int compareAttendanceKeys(String a, String b) {
  final int dateCmp = attendanceKeyToDateTime(a).compareTo(
    attendanceKeyToDateTime(b),
  );
  if (dateCmp != 0) {
    return dateCmp;
  }
  return attendanceSessionNumber(a).compareTo(attendanceSessionNumber(b));
}

String attendanceMonthId(String attendanceKey) {
  final dt = attendanceKeyToDateTime(attendanceKey);
  return '${dt.month}-${dt.year}';
}

String buildAttendanceSessionKey({
  required DateTime date,
  required int sessionNumber,
}) {
  return '${date.toTimestampStringShort(false)}$attendanceSessionDelimiter'
      '${sessionNumber.toString().padLeft(3, '0')}';
}

bool attendanceKeyMatchesDate(String attendanceKey, DateTime date) {
  final attDt = attendanceKeyToDateTime(attendanceKey);
  return attDt.year == date.year &&
      attDt.month == date.month &&
      attDt.day == date.day;
}

int nextAttendanceSessionNumberForDate(
  Iterable<String> attendanceKeys,
  DateTime date,
) {
  int maxSession = 0;
  for (final key in attendanceKeys) {
    if (!attendanceKeyMatchesDate(key, date)) continue;
    final int n = attendanceSessionNumber(key);
    if (n > maxSession) {
      maxSession = n;
    }
  }
  return maxSession + 1;
}

/// The attendance keys of [classData] for sessions that were held, i.e. at
/// least one student attended. All-absent records are not sessions taught.
Iterable<String> heldAttendanceKeys(ClassData classData) => classData
    .attendance
    .entries
    .where((entry) => entry.value.values.any((status) => status.isPresent))
    .map((entry) => entry.key);

/// The teacher credited with a session of a class on [day].
///
/// It is whoever was assigned the class at the end of that day, so sessions
/// on the day of a move go to the new teacher. Days before the class's first
/// recorded assignment go to that first teacher; a class with no history at
/// all goes to [currentTeacherId].
String? teacherForClassOn({
  required List<ClassTeacherAssignment> assignments,
  required String? currentTeacherId,
  required DateTime day,
}) {
  if (assignments.isEmpty) return currentTeacherId;
  final endOfDay = DateTime(
    day.year,
    day.month,
    day.day + 1,
  ).subtract(const Duration(milliseconds: 1));
  for (final assignment in assignments) {
    if (assignment.interval.contains(endOfDay)) return assignment.teacherId;
  }
  final first = assignments.reduce(
    (a, b) => a.interval.validFrom.isAfter(b.interval.validFrom) ? b : a,
  );
  return endOfDay.isBefore(first.interval.validFrom) ? first.teacherId : null;
}

/// The held session keys of each class credited to [teacherId], sorted.
///
/// Sessions count for whoever taught the class on their date, so moving a
/// class to another teacher only moves its later sessions.
Map<String, List<String>> teacherSessionKeysByClass({
  required String teacherId,
  required Set<String> currentClassIds,
  required Map<String, ClassData> classes,
  required Map<String, List<ClassTeacherAssignment>> assignmentsByClass,
}) {
  final result = <String, List<String>>{};
  for (final MapEntry(key: classId, value: classData) in classes.entries) {
    final assignments = assignmentsByClass[classId] ?? const [];
    if (!currentClassIds.contains(classId) &&
        !assignments.any((a) => a.teacherId == teacherId)) {
      continue;
    }
    final keys = [
      for (final key in heldAttendanceKeys(classData))
        if (teacherForClassOn(
              assignments: assignments,
              currentTeacherId: currentClassIds.contains(classId)
                  ? teacherId
                  : null,
              day: attendanceKeyToDateTime(key),
            ) ==
            teacherId)
          key,
    ]..sort(compareAttendanceKeys);
    if (keys.isNotEmpty || currentClassIds.contains(classId)) {
      result[classId] = keys;
    }
  }
  return result;
}

/// Student-session counts for one teacher, matching what they are paid for:
/// from [teacherPayByLessonStartMonth] on, each lesson credited to them adds
/// one per student actively enrolled at it, present or not; before that, each
/// student marked present adds one. Split into the calendar month of [now],
/// term [termIndex], and all time up to [now] including [priorSessionCount].
({int month, int term, int allTime}) teacherSessionTotals({
  required Map<String, List<String>> sessionKeysByClass,
  required Map<String, ClassData> classes,
  required GlobalState globalState,
  required int termIndex,
  required int priorSessionCount,
  DateTime? now,
}) {
  final today = now ?? DateTime.now();
  int month = 0, term = 0, allTime = priorSessionCount;
  for (final MapEntry(key: classId, value: keys)
      in sessionKeysByClass.entries) {
    final attendance = classes[classId]?.attendance ?? const {};
    for (final key in keys) {
      final day = attendanceKeyToDateTime(key);
      if (day.isAfter(today)) continue;
      final present = day.isBefore(teacherPayByLessonStartMonth)
          ? (attendance[key]?.values ?? const <AttendanceType>[])
                .where((status) => status.isPresent)
                .length
          : attendance[key]?.length ?? 0;
      if (day.year == today.year && day.month == today.month) month += present;
      if (monthKeyToTermIndex(globalState, key) == termIndex) term += present;
      allTime += present;
    }
  }
  return (month: month, term: term, allTime: allTime);
}

int monthKeyToTermIndex(GlobalState gs, String monthKey) {
  final dt = attendanceKeyToDateTime(monthKey);
  int counter = 0;
  for (final term in gs.terms) {
    // A term ends at 00:00 on its end day, so that day is the next term's.
    if (!term.hasEndDateSet || dt.isBefore(term.endDay)) {
      return counter;
    } else {
      counter += 1;
    }
  }
  return gs.terms.isEmpty
      ? throw Exception('Month key to term index failed')
      : gs.terms.length - 1;
}

int? timestampToTermIndex(GlobalState gs, int timestamp) {
  final moment = DateTime.fromMillisecondsSinceEpoch(timestamp);
  final index = gs.terms.indexWhere((term) => term.containsDay(moment));
  return index < 0 ? null : index;
}

List<TermData> rebuildTermsAfterEndDateChange({
  required List<TermData> terms,
  required int currentTabIndex,
  required int newEndDateMillis,
}) {
  final List<TermData> newData = [
    ...terms.sublist(0, currentTabIndex),
    TermData(
      termEndDate: newEndDateMillis,
      termName: terms[currentTabIndex].termName,
      termStartDate: terms[currentTabIndex].termStartDate,
    ),
  ];
  if (currentTabIndex >= terms.length - 1) {
    return newData;
  }

  // The next term starts at the moment this one ends: 00:00 on the end day.
  final int shiftMillis =
      newEndDateMillis - terms[currentTabIndex + 1].termStartDate;
  if (shiftMillis == 0) {
    newData.addAll(terms.sublist(currentTabIndex + 1));
    return newData;
  }

  for (final term in terms.sublist(currentTabIndex + 1)) {
    newData.add(
      TermData(
        termEndDate: term.termEndDate + shiftMillis,
        termName: term.termName,
        termStartDate: term.termStartDate + shiftMillis,
      ),
    );
  }
  return newData;
}

bool hasRolesForRoute(Routes route) =>
    route.requiredRoles.isEmpty ||
    route.requiredRoles.contains(role) ||
    route.requiredRoles.contains('admin') && isAdmin;

extension DateUtils on DateTime {
  String toTimestampString([bool pad = true]) =>
      "${day.toString().padLeft(pad ? 2 : 0, '0')}-${month.toString().padLeft(pad ? 2 : 0, '0')}-${year.toString()} ${hour.toString().padLeft(pad ? 2 : 0)}:${minute.toString().padLeft(pad ? 2 : 0, '0')}:${second.toString().padLeft(pad ? 2 : 0)}";
  String toTimestampStringShort([bool pad = true]) =>
      "${day.toString().padLeft(pad ? 2 : 0, '0')}-${month.toString().padLeft(pad ? 2 : 0, '0')}-${year.toString()}";

  bool isSameDayAs(DateTime other) => DateTime(
    year,
    month,
    day,
  ).isAtSameMomentAs(DateTime(other.year, other.month, other.day));
}

/// Whether Term Details should list [student] under [term] for a class.
/// A student who joined after the term ended is left out, so a bulk
/// allocation on a past term cannot bill them for it. A student who already
/// has an allocation for that term and class is always listed, so existing
/// data stays visible and editable.
bool studentBelongsToTerm({
  required StudentData student,
  required TermData term,
  required bool hasAllocation,
}) {
  if (hasAllocation) return true;
  final joined = student.onboardedAt;
  if (joined == null || !term.hasEndDateSet) return true;
  return joined < term.termEndDate;
}
