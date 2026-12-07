part of axis_dashboard;

/// Pulses its skeleton children while content loads.
class AxisShimmer extends StatefulWidget {
  final Widget child;
  const AxisShimmer({required this.child, super.key});

  @override
  State<AxisShimmer> createState() => _AxisShimmerState();
}

class _AxisShimmerState extends State<AxisShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween<double>(begin: 0.45, end: 1).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    ),
    child: widget.child,
  );
}

/// A grey placeholder block.
class AxisSkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;

  const AxisSkeletonBox({
    this.width,
    this.height = 14,
    this.radius = 6,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: AxisColors.blackPurple30,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

/// A placeholder shaped like a table: a toolbar, a header and [rows] rows.
class AxisTableSkeleton extends StatelessWidget {
  final int rows;
  final int columns;

  const AxisTableSkeleton({this.rows = 10, this.columns = 6, super.key});

  @override
  Widget build(BuildContext context) => AxisShimmer(
    key: const ValueKey('table-skeleton'),
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          color: AxisColors.blackPurple20.withValues(alpha: 0.45),
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      // Scrolls (never by the user) so a short space clips rather than
      // overflows.
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  AxisSkeletonBox(width: 160, height: 40),
                  SizedBox(width: 12),
                  AxisSkeletonBox(width: 300, height: 40),
                ],
              ),
              const SizedBox(height: 24),
              for (var row = 0; row <= rows; row++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Row(
                    children: [
                      AxisSkeletonBox(width: 200, height: row == 0 ? 18 : 14),
                      for (var column = 1; column < columns; column++) ...[
                        const SizedBox(width: 24),
                        AxisSkeletonBox(width: 90, height: row == 0 ? 18 : 14),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A generic placeholder for a loading section: a few lines of text.
class AxisContentSkeleton extends StatelessWidget {
  const AxisContentSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(12),
    child: AxisShimmer(
      key: ValueKey('content-skeleton'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AxisSkeletonBox(width: 180, height: 20),
          SizedBox(height: 14),
          AxisSkeletonBox(width: 160),
          SizedBox(height: 10),
          AxisSkeletonBox(width: 120),
        ],
      ),
    ),
  );
}
