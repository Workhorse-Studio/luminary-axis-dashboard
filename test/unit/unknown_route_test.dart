// A link to a page with no route (e.g. /#/students) opens the dashboard
// instead of failing.
import 'package:axis_dashboard/main.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final name in ['/students', '/dev', '/no-such-page']) {
    test('$name falls back to the dashboard', () {
      final route = unknownRouteFallback(RouteSettings(name: name));
      expect(route.settings.name, Routes.dashboard.slug);
    });
  }
}
