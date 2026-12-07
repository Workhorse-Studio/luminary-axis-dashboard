part of axis_dashboard;

class FutureBuilderTemplate<T> extends StatelessWidget {
  final Future<T> future;
  final Widget Function(BuildContext, AsyncSnapshot<T>) builder;
  final String Function(Object?)? errorMsg;

  /// Shown while loading; a pulsing skeleton by default.
  final WidgetBuilder? loading;

  FutureBuilderTemplate({
    required this.future,
    required this.builder,
    this.errorMsg,
    this.loading,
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
          print(errorMsg?.call(snapshot.error) ?? 'An error occurred.');
          print(snapshot.error);
          print(snapshot.stackTrace);
          return Text(errorMsg?.call(snapshot.error) ?? 'An error occurred.');
        }
      },
    );
  }
}
