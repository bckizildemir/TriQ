# Crash reports (Sentry)

Sentry organization `triq`, project `triq-ios`, EU data region, Developer (free) plan. It mails the account
address when a new issue appears. The account signs in with Google.

## What is sent

Crashes only. A kill for memory or a hang that the SDK infers after the fact (watchdog termination) counts as a
crash and has no stack. A report holds:

- the crash type, the stack (function addresses, thread and queue names) and, for a bad memory access, the fault
  address;
- the device model, iOS and kernel version, screen size, locale, memory size and free memory, low power mode and
  the jailbreak flag;
- the app version and build, its start time and the binary's id;
- the SDK's random installation id.

`CrashReporting` turns tracing, sessions, replay, screenshots, view hierarchy, breadcrumbs and swizzling off;
`CrashReportScrubber` blanks every message and drops the user's email, any other text, CPU registers, the folders
in binary paths and the SDK's hash of the device. The project does not store IP addresses.
Never call `SentrySDK.addBreadcrumb`: a watchdog report sends stored breadcrumbs past the scrubber.

Sentry also derives a city from the sender's address on its side. The project's advanced data scrubbing rule
`[Remove] [Anything] from [$user.geo.**]` (Settings > Projects > triq-ios > Security & Privacy) stops that. A new
project needs the same rule, and the org's "Prevent Storing of IP Addresses" and default scrubbers.

The installation id stays the same from launch to launch, so `PrivacyInfo.xcprivacy` declares crash data as linked
to identity. The App Privacy answers in App Store Connect must say the same: Crash Data, linked to the user, not
used for tracking, for App Functionality.

| Build | Sends | Environment |
| --- | --- | --- |
| Release (TestFlight, App Store) | yes | `production` |
| Debug on an iPhone | yes | `staging` |
| Debug on a simulator, unit tests | no | |

## Set up a machine

1. Client key: add `SENTRY_DSN` to `TTB/Secrets.xcconfig` (format in the template). Take it from Sentry >
   Settings > Projects > triq-ios > Client Keys.
2. Upload tool: `npm install -g @sentry/cli` (4.x, the command is `sentry`).
3. Upload token: Sentry > Settings > Developer Settings > Organization Tokens, then store it without printing it:
   copy it, and run
   `printf 'add-generic-password -U -a %s -s sentry-triq-auth-token -w %s\n' "$USER" "$(pbpaste)" | security -i; pbcopy </dev/null`.
   A CI machine sets the secret `SENTRY_AUTH_TOKEN` instead.

## Symbols

A Release archive uploads its dSYMs in the last build phase (`Scripts/upload-sentry-dsyms.sh`) and waits until
Sentry has processed them. If the app's dSYM is missing or the upload cannot happen, the archive stops with the
reason. To archive anyway, pass `SENTRY_UPLOAD_OPTIONAL=YES`, then upload later: `Scripts/upload-sentry-dsyms.sh <path to the .xcarchive>`.

## Check the whole path

On a simulator, with a Debug build (staging Firebase):

```bash
bundle=app.berke.can.kizildemir.ttb.staging
SIMCTL_CHILD_TRIQ_SENTRY_DEBUG=1 SIMCTL_CHILD_TRIQ_SENTRY_TEST_CRASH=1 xcrun simctl launch <udid> $bundle
# The app crashes after 3 seconds. The report goes out on the next launch:
SIMCTL_CHILD_TRIQ_SENTRY_DEBUG=1 xcrun simctl launch <udid> $bundle
```

A Debug build has no dSYM: build with `DEBUG_INFORMATION_FORMAT=dwarf-with-dsym ENABLE_DEBUG_DYLIB=NO` and
upload the `.app.dSYM` folder with the script.
