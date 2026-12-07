part of axis_dashboard;

FirebaseFirestore? _firestoreOverride;
FirebaseFirestore? _defaultFirestore;

FirebaseFirestore get firestore =>
    _firestoreOverride ??= _defaultFirestore ??= kDebugMode
    ? (FirebaseFirestore.instance..useFirestoreEmulator('127.0.0.1', 8080))
    : FirebaseFirestore.instance;

/// Replaces remote services for hermetic integration and functional tests.
///
/// Keeping this seam here prevents tests from ever connecting to production or
/// a developer's emulator by accident.
void overrideFirestoreForTesting(FirebaseFirestore instance) {
  _firestoreOverride = instance;
  dashboardCache.resetAll();
  forgetUserProfile();
}

void resetFirestoreOverride() {
  _firestoreOverride = null;
  dashboardCache.resetAll();
  forgetUserProfile();
}

/// How long a read may take before Firestore's connection is treated as
/// stalled; a retry is given twice as long. Reads of this dashboard's data
/// take well under a second. A stalled connection otherwise leaves a page
/// loading until the SDK gives up ten seconds later and reports the client
/// offline, and the read fails (or a query returns nothing) for good.
Duration firestoreReadTimeout = const Duration(seconds: 5);

/// How many times [firestoreRead] tries a read before reporting it failed.
const int firestoreReadAttempts = 2;

/// Bumped by each [restartFirestoreNetwork]: a read that started on an older
/// connection retries on the new one instead of restarting it again.
int _connectionGeneration = 0;
Future<void>? _networkRestart;

/// Closes Firestore's connection to the backend and opens a new one, as a
/// browser refresh would.
///
/// A stalled request on the connection (a dropped or buffered stream) is
/// never answered, and every later read waits behind it; reopening the
/// connection sends them again. Restarts at the same time share one.
Future<void> restartFirestoreNetwork() => _networkRestart ??= () async {
  _connectionGeneration++;
  try {
    await firestore.disableNetwork().timeout(const Duration(seconds: 5));
    await firestore.enableNetwork().timeout(const Duration(seconds: 5));
  } catch (error) {
    debugPrint('Firestore connection restart failed: $error');
  } finally {
    _networkRestart = null;
  }
}();

/// Runs [read], a Firestore read, within [firestoreReadTimeout] (a retry
/// within twice that).
///
/// When it stalls or the client reports itself offline, the connection is
/// reopened ([restartFirestoreNetwork]) and the read tried again, up to
/// [attempts] times; then the error is thrown, so a page can offer Retry
/// instead of loading forever. Other errors (a denied read) are thrown at
/// once.
Future<T> firestoreRead<T>(
  Future<T> Function() read, {
  int attempts = firestoreReadAttempts,
}) async {
  for (var attempt = 1; ; attempt++) {
    final generation = _connectionGeneration;
    try {
      return await read().timeout(firestoreReadTimeout * attempt);
    } catch (error) {
      if (attempt >= attempts || !isFirestoreConnectionFailure(error)) {
        rethrow;
      }
      debugPrint('Firestore read stalled ($error); reconnecting.');
      if (generation == _connectionGeneration) {
        await restartFirestoreNetwork();
      } else {
        await _networkRestart;
      }
    }
  }
}

/// Whether [error] means the backend could not be reached in time, rather
/// than that the read itself was refused.
bool isFirestoreConnectionFailure(Object error) =>
    error is TimeoutException ||
    (error is FirebaseException &&
        const {'unavailable', 'deadline-exceeded'}.contains(error.code));

/// Reads from the server only. A stalled client otherwise answers a query
/// from its (empty) local cache, and a page shows, and keeps, no rows.
const GetOptions serverRead = GetOptions(source: Source.server);
