part of axis_dashboard;

FirebaseAuth? _authOverride;
FirebaseAuth? _defaultAuth;

FirebaseAuth get auth =>
    _authOverride ??= _defaultAuth ??= FirebaseAuth.instance;

/// Points debug builds at the local Auth emulator.
///
/// It is awaited before anything signs in: started without waiting, the
/// debug sign-in could reach production Auth first.
Future<void> connectDebugAuthEmulator() async {
  if (kDebugMode && _authOverride == null) {
    await auth.useAuthEmulator('127.0.0.1', 9099);
  }
}

void overrideAuthForTesting(FirebaseAuth instance) {
  _authOverride = instance;
  forgetUserProfile();
}

void resetAuthOverride() {
  _authOverride = null;
  forgetUserProfile();
}

Future<bool> isUserAdmin() async {
  final token = await auth.currentUser!.getIdTokenResult();
  return token.claims!.containsKey('role') && token.claims!['role'] == 'admin';
}
