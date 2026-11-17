import 'package:axis_dashboard/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ConduitConfiguration', () {
    test('does not enable Conduit without both deployment values', () {
      expect(
        const ConduitConfiguration(projectKey: '', ingestUrl: '').options,
        isNull,
      );
    });

    test('rejects a non-HTTP ingest URL', () {
      expect(
        const ConduitConfiguration(
          projectKey: 'axis-dashboard',
          ingestUrl: 'ftp://conduit.example.test',
        ).options,
        isNull,
      );
    });

    test('builds SDK options from valid deployment configuration', () {
      final options = const ConduitConfiguration(
        projectKey: ' axis-dashboard ',
        ingestUrl: 'https://conduit.example.test/',
      ).options;

      expect(options, isNotNull);
      expect(options!.projectKey, 'axis-dashboard');
      expect(options.ingestBaseUri, Uri.parse('https://conduit.example.test/'));
      expect(options.bootstrapConfig, isNotNull);
    });
  });
}
