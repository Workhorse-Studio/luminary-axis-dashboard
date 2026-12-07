part of axis_dashboard;

class FutureBuilderTemplate<T> extends StatelessWidget {
  final Future<T> future;
  final Widget Function(BuildContext, AsyncSnapshot<T>) builder;
  final String Function(Object?)? errorMsg;

  /// Shown while loading; a pulsing skeleton by default.
  final WidgetBuilder? loading;

  /// Offered as a Retry button when the load fails.
  final VoidCallback? onRetry;

  FutureBuilderTemplate({
    required this.future,
    required this.builder,
    this.errorMsg,
    this.loading,
    this.onRetry,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: future,
      builder: (ctx, snapshot) {
        // A new future keeps showing the previous data until it completes.
        if (snapshot.hasData) {
          return builder(ctx, snapshot);
        } else if (snapshot.connectionState == ConnectionState.waiting) {
          return loading?.call(ctx) ??
              const Align(
                alignment: Alignment.topLeft,
                child: AxisContentSkeleton(),
              );
        } else {
          final message =
              errorMsg?.call(snapshot.error) ?? 'An error occurred.';
          debugPrint('$message\n${snapshot.error}\n${snapshot.stackTrace}');
          if (onRetry == null) return Text(message);
          return AxisLoadError(
            message: message,
            error: snapshot.error,
            onRetry: onRetry!,
          );
        }
      },
    );
  }
}

/// A load that failed: what failed, why, and a Retry button.
///
/// Shown instead of a skeleton that would otherwise never go away. A
/// connection failure says so; Retry reopens the connection first.
class AxisLoadError extends StatelessWidget {
  final String message;
  final Object? error;
  final VoidCallback onRetry;

  const AxisLoadError({
    required this.message,
    required this.onRetry,
    this.error,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    final reason = error == null
        ? null
        : isFirestoreConnectionFailure(error)
        ? 'The database could not be reached. Check the connection and retry.'
        : '$error';
    return Padding(
      key: const ValueKey('load-error'),
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message, style: body2),
          if (reason != null) ...[
            const SizedBox(height: 8),
            Text(reason, style: body2),
          ],
          const SizedBox(height: 16),
          OutlinedButton.icon(
            key: const ValueKey('load-error-retry'),
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 44),
              foregroundColor: AxisColors.lilacPurple20,
              side: BorderSide(
                color: AxisColors.blackPurple30.withValues(alpha: 0.8),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            onPressed: () async {
              if (error != null && isFirestoreConnectionFailure(error)) {
                await restartFirestoreNetwork();
              }
              onRetry();
            },
          ),
        ],
      ),
    );
  }
}
