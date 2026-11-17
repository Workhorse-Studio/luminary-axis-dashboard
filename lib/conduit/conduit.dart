part of '../main.dart';

const String _conduitProjectKey = String.fromEnvironment(
  'CITADEL_CONDUIT_PROJECT_KEY',
);
const String _conduitIngestUrl = String.fromEnvironment(
  'CITADEL_CONDUIT_INGEST_URL',
);

/// Compile-time configuration for the Citadel Conduit browser SDK.
///
/// Both values must be supplied by the deployment environment. The project
/// key is public browser configuration; credentials must never be put here.
class ConduitConfiguration {
  const ConduitConfiguration({
    required this.projectKey,
    required this.ingestUrl,
  });

  const ConduitConfiguration.fromEnvironment()
    : projectKey = _conduitProjectKey,
      ingestUrl = _conduitIngestUrl;

  final String projectKey;
  final String ingestUrl;

  ConduitSdkOptions? get options {
    final normalizedProjectKey = projectKey.trim();
    final ingestBaseUri = Uri.tryParse(ingestUrl.trim());
    if (normalizedProjectKey.isEmpty ||
        ingestBaseUri == null ||
        !ingestBaseUri.hasScheme ||
        ingestBaseUri.host.isEmpty ||
        (ingestBaseUri.scheme != 'https' && ingestBaseUri.scheme != 'http')) {
      return null;
    }

    // This fallback keeps the monitored app usable when remote configuration
    // is temporarily unavailable. The remote configuration remains
    // authoritative whenever the SDK can fetch it.
    return ConduitSdkOptions(
      projectKey: normalizedProjectKey,
      ingestBaseUri: ingestBaseUri,
      bootstrapConfig: const ConduitProjectConfig(),
    );
  }
}

Future<bool> initializeConduit({
  ConduitConfiguration configuration =
      const ConduitConfiguration.fromEnvironment(),
  ConduitSdk? sdk,
}) async {
  final options = configuration.options;
  if (options == null) {
    return false;
  }

  final client = sdk ?? conduit;
  await client.initialize(options);
  return true;
}

void identifyConduitUser(User? user) {
  if (!conduit.isInitialized || user == null) {
    return;
  }
  conduit.identify(
    user.uid,
    traits: <String, Object?>{
      if (role.isNotEmpty) 'role': role,
    },
  );
}

void recordConduitNavigation(String routeName) {
  if (!conduit.isInitialized) {
    return;
  }
  conduit
    ..setPageContext(<String, Object?>{'route': routeName})
    ..capturePageview(
      url: Uri.base.replace(path: routeName, query: null, fragment: null),
      kind: 'virtual',
    );
}
