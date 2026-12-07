part of axis_dashboard;

/// Shows [child] only to a signed-in user whose role may open this route.
///
/// [child] is not built until Firebase Auth has a user and their profile
/// (and so [role]) is loaded. A page therefore never reads Firestore before
/// it is signed in: such reads are denied, and a page that loaded in
/// `initState` kept showing the failure until the browser was refreshed.
/// When the user signs in (on the login page pushed on top), this page
/// builds [child] then, so it loads without a refresh. If the profile cannot
/// be read (the connection stalls), it says so and offers Retry rather than
/// showing the skeleton for ever.
class ProtectedPage extends StatefulWidget {
  final Routes redirectOnIncorrectRole;
  final Widget child;
  const ProtectedPage({
    required this.child,
    required this.redirectOnIncorrectRole,
    super.key,
  });

  @override
  State<StatefulWidget> createState() => ProtectedPageState();
}

class ProtectedPageState extends State<ProtectedPage> {
  StreamSubscription<User?>? _authChanges;

  /// The user [ProtectedPage.child] was shown to; null while it is hidden.
  String? _allowedUid;
  String? _routeName;
  bool _redirectScheduled = false;

  /// Why the profile could not be read; null while loading or loaded.
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _authChanges = auth.authStateChanges().listen((_) => _check());
    _check();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_routeName == null) {
      _routeName = ModalRoute.of(context)?.settings.name;
      // A profile loaded by an earlier page lets this one show at once.
      final user = auth.currentUser;
      if (user != null && cachedUserProfile != null && _allowed()) {
        _allowedUid = user.uid;
      }
    }
  }

  bool _allowed() {
    // A sub-page (`/teachers/<id>`) needs the roles of the page it is under.
    final route = routeForName(_routeName);
    return route == null || hasRolesForRoute(route);
  }

  Future<void> _check() async {
    final user = auth.currentUser;
    if (user == null) {
      if (_allowedUid != null && mounted) setState(() => _allowedUid = null);
      _redirect(Routes.login);
      return;
    }
    try {
      await loadUser();
    } catch (error) {
      debugPrint('The signed-in profile could not be read: $error');
      if (mounted && auth.currentUser?.uid == user.uid) {
        setState(() => _loadError = error);
      }
      return;
    }
    if (!mounted || auth.currentUser?.uid != user.uid) return;
    if (_loadError != null) setState(() => _loadError = null);
    if (_allowed()) {
      if (_allowedUid != user.uid) setState(() => _allowedUid = user.uid);
    } else {
      if (_allowedUid != null) setState(() => _allowedUid = null);
      _redirect(widget.redirectOnIncorrectRole);
    }
  }

  /// Opens [target] over this page, unless this page is already [target] or
  /// another page is on top (that page redirects for itself).
  void _redirect(Routes target) {
    if (_redirectScheduled) return;
    _redirectScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _redirectScheduled = false;
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null || !route.isCurrent) return;
      if (route.settings.name != target.slug) {
        Navigator.of(context).pushNamed(target.slug);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_allowedUid != null && _allowedUid == auth.currentUser?.uid) {
      return widget.child;
    }
    final error = _loadError;
    return Scaffold(
      backgroundColor: AxisColors.blackPurple50,
      body: Align(
        alignment: Alignment.topLeft,
        child: error == null
            ? const AxisContentSkeleton()
            : AxisLoadError(
                message: 'Your account could not be loaded.',
                error: error,
                onRetry: () {
                  setState(() => _loadError = null);
                  _check();
                },
              ),
      ),
    );
  }

  @override
  void dispose() {
    _authChanges?.cancel();
    super.dispose();
  }
}
