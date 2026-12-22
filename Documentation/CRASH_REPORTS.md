# Crash reports (PostHog)

The app already sends crashes: `config.errorTrackingConfig.autoCapture` in `TTB/Analytics/AnalyticsBackend.swift`, only in
Release builds and only after the user allowed analytics. Without the build's dSYMs PostHog shows addresses, not lines.

## Once per Mac

1. Install PostHog's CLI: `brew install posthog/tap/hog`.
2. In the checkout you release from: `hog auth login --region eu`, and pick the project the app reports to in the browser.
   This writes `posthog.json` (host and project id, no key) into that folder.

No key goes into this repository or into `Secrets.xcconfig`.

## Every release

After the archive, before the upload to TestFlight:

```sh
Scripts/upload-dsyms.sh --check <path>/TriQ.xcarchive   # sends nothing
Scripts/upload-dsyms.sh <path>/TriQ.xcarchive
```

A failure stops with a message and exit 1. The dSYMs stay in the archive, so a failed upload can be repeated later.

## Why not an Xcode build phase

PostHog's guide adds a Run Script phase. That needs `ENABLE_USER_SCRIPT_SANDBOXING = NO`, and the uploader fails a Release
build on a machine without `hog`, which would break the "Build Release for device" CI step. The cost of a separate step: a
release that skips it ships without readable crashes.
