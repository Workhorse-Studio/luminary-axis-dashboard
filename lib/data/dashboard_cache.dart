part of axis_dashboard;

/// A value loaded from Firestore and kept for [maxAge].
///
/// Concurrent loads share one request. [peek] returns the last value even
/// when it is stale, so a page can show it at once and refresh behind it.
/// A load that stalls is retried on a new connection ([firestoreRead]).
class CachedValue<T> {
  CachedValue(this._load, {this.maxAge = const Duration(minutes: 2)});

  final Future<T> Function() _load;
  final Duration maxAge;
  T? _value;
  DateTime? _loadedAt;
  Future<T>? _inFlight;
  int _generation = 0;

  /// The last loaded value, fresh or not.
  T? get peek => _value;

  /// The value if it is still fresh, otherwise null. Lets a page use what
  /// another page has just read without reading it again.
  T? get fresh => isFresh ? _value : null;

  bool get isFresh =>
      _loadedAt != null && DateTime.now().difference(_loadedAt!) < maxAge;

  Future<T> get({bool force = false}) {
    if (!force && isFresh) return Future<T>.value(_value as T);
    final existing = _inFlight;
    if (existing != null) return existing;
    final generation = _generation;
    late final Future<T> load;
    load = firestoreRead(_load)
        .then((value) {
          // After a reset (another database, a sign-out) the result is
          // returned to its caller but not kept.
          if (generation == _generation) {
            _value = value;
            _loadedAt = DateTime.now();
          }
          return value;
        })
        .whenComplete(() {
          if (identical(_inFlight, load)) _inFlight = null;
        });
    return _inFlight = load;
  }

  /// Stores [value] as freshly loaded (another page read the same data).
  void prime(T value) {
    _value = value;
    _loadedAt = DateTime.now();
  }

  /// Makes the next [get] load again; [peek] keeps the old value.
  void invalidate() => _loadedAt = null;

  /// Forgets the value entirely (a different database, a sign-out).
  void reset() {
    _generation++;
    _value = null;
    _loadedAt = null;
    _inFlight = null;
  }
}

/// Collections several admin pages read, shared so moving between pages does
/// not fetch them again.
class DashboardCache {
  final globalState = CachedValue<GlobalState>(
    () async => GlobalState.fromJson(
      (await firestore.collection('global').doc('state').get(serverRead))
          .data()!,
    ),
  );

  /// Every class, by ID.
  final classes = CachedValue<Map<String, ClassData>>(() async {
    final snapshot = await firestore.collection('classes').get(serverRead);
    return <String, ClassData>{
      for (final document in snapshot.docs)
        document.id: ClassData.fromJson(document.data()),
    };
  });

  /// Teachers and admins (admins can teach), by ID.
  final staff = CachedValue<Map<String, JSON>>(() async {
    final snapshot = await firestore
        .collection('users')
        .where('role', whereIn: const ['teacher', 'admin'])
        .get(serverRead);
    return <String, JSON>{
      for (final document in snapshot.docs) document.id: document.data(),
    };
  });

  /// Every student's profile, by ID. The Dashboard primes it with the
  /// students it reads; Teacher Details uses it when fresh.
  final students = CachedValue<Map<String, JSON>>(() async {
    final snapshot = await firestore
        .collection('users')
        .where('role', isEqualTo: 'student')
        .get(serverRead);
    return <String, JSON>{
      for (final document in snapshot.docs) document.id: document.data(),
    };
  });

  final assignmentsByClass =
      CachedValue<Map<String, List<ClassTeacherAssignment>>>(
        () => classRosterRepository.assignmentsByClass(),
      );

  final allocations = CachedValue<Map<String, TermAllocation>>(
    () => loadTermAllocations(),
  );

  List<CachedValue<Object?>> get _all => <CachedValue<Object?>>[
    globalState,
    classes,
    staff,
    students,
    assignmentsByClass,
    allocations,
  ];

  void invalidateAll() {
    for (final value in _all) {
      value.invalidate();
    }
  }

  void resetAll() {
    for (final value in _all) {
      value.reset();
    }
  }
}

final DashboardCache dashboardCache = DashboardCache();

/// Splits [ids] into Firestore `whereIn` batches (at most 30 each).
Iterable<List<String>> whereInBatches(Iterable<String> ids) sync* {
  final list = ids.toSet().toList();
  for (var i = 0; i < list.length; i += 30) {
    yield list.sublist(i, min(i + 30, list.length));
  }
}

/// The documents of [collection] with the given IDs, read in batches.
Future<Map<String, JSON>> documentsByIds(
  String collection,
  Iterable<String> ids,
) async {
  final snapshots = await Future.wait([
    for (final batch in whereInBatches(ids))
      firestoreRead(
        () => firestore
            .collection(collection)
            .where(FieldPath.documentId, whereIn: batch)
            .get(serverRead),
      ),
  ]);
  return <String, JSON>{
    for (final snapshot in snapshots)
      for (final document in snapshot.docs) document.id: document.data(),
  };
}
