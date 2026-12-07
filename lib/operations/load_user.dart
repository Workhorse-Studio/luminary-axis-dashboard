part of axis_dashboard;

String? _profileUid;
JSON? _profile;
Future<JSON?>? _profileLoad;

/// The signed-in user's profile, already loaded, or null.
JSON? get cachedUserProfile =>
    auth.currentUser != null && auth.currentUser!.uid == _profileUid
    ? _profile
    : null;

/// Loads the signed-in user's profile and sets [role] and [isAdmin].
///
/// The profile is read once per signed-in user and shared by every page;
/// [refresh] reads it again (a new sign-in). Loads at the same time share one
/// read.
Future<JSON?> loadUser({bool refresh = false}) async {
  final user = auth.currentUser;
  if (user == null) return null;
  if (refresh || user.uid != _profileUid) {
    _profileUid = user.uid;
    _profile = null;
    _profileLoad = null;
  }
  final cached = _profile;
  if (cached != null) {
    _applyProfile(cached);
    return cached;
  }
  final load = _profileLoad ??= _readProfile(user);
  try {
    final userData = await load;
    // A sign-out or another sign-in while reading makes this result stale.
    if (auth.currentUser?.uid != user.uid) return null;
    if (userData != null) _applyProfile(userData);
    return userData;
  } finally {
    if (identical(_profileLoad, load)) _profileLoad = null;
  }
}

Future<JSON?> _readProfile(User user) async {
  final userData = (await firestoreRead(
    () => firestore.collection('users').doc(user.uid).get(serverRead),
  )).data();
  // Only a profile is kept: an account without one is checked again later.
  if (userData != null && _profileUid == user.uid) _profile = userData;
  return userData;
}

void _applyProfile(JSON userData) {
  role = userData['role'] as String;
  isAdmin = role == 'admin';
  identifyConduitUser(auth.currentUser);
}

/// Forgets the loaded profile (sign-out, tests).
void forgetUserProfile() {
  _profileUid = null;
  _profile = null;
  _profileLoad = null;
}
