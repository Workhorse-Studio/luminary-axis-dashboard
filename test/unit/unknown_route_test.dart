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

  group('teacher details link', () {
    test('carries the teacher and the term', () {
      expect(teacherDetailsPath('t1', termIndex: 2), '/teachers/t1?term=2');
      expect(teacherDetailsPath('t1'), '/teachers/t1');
    });

    test('opens Teacher Details, not the dashboard', () {
      final route = generateAppRoute(
        const RouteSettings(name: '/teachers/t1?term=2'),
      );
      expect(route, isNotNull);
      expect(route!.settings.name, '/teachers/t1?term=2');
      expect(generateAppRoute(const RouteSettings(name: '/teachers')), isNull);
      expect(
        generateAppRoute(const RouteSettings(name: '/teachers/t1/x')),
        isNull,
      );
      expect(generateAppRoute(const RouteSettings(name: '/')), isNull);
    });

    test('needs the Teachers page\'s roles', () {
      expect(routeForName('/teachers/t1?term=2'), Routes.teachers);
      expect(routeForName('/teachers'), Routes.teachers);
      expect(routeForName('/termDetails'), Routes.termDetails);
      expect(routeForName('/nowhere'), isNull);
    });
  });
}
