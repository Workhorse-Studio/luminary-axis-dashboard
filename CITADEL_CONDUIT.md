# Citadel Conduit

The dashboard uses the Citadel Conduit browser SDK for session analytics,
interaction capture, performance diagnostics, browser errors, and virtual
page views.

Conduit starts only when both deployment values are provided. They must come
from the Citadel Conduit project configuration:

```sh
flutter build web --release \
  --dart-define=CITADEL_CONDUIT_PROJECT_KEY=<citadel-project-key> \
  --dart-define=CITADEL_CONDUIT_INGEST_URL=<https-ingest-base-url>
```

The project key is browser-visible by design; do not add credentials, service
account JSON, or other secrets to `--dart-define` values. The SDK fetches its
remote configuration from the ingest service, including collection consent,
sampling, masking, and capture settings. If the service configuration cannot
be reached temporarily, the SDK uses its safe local default configuration and
keeps the dashboard available.

Without both defines, Conduit is disabled. This is intentional for local
development and deployments that do not yet have a provisioned Conduit
project.
