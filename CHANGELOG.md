Honeycomb OpenTelemetry SDK Changelog

## v.Next

* fix: End and export `URLSession` spans for tasks whose session has no delegate and that have no task delegate. This covers requests made through `URLSession.shared`, such as `URLSession.shared.data(for:)` and `URLSession.shared.dataTask(with:completionHandler:)`, and through sessions created without a delegate before `Honeycomb.configure`. Previously these spans were started but never ended, so they were not exported.
* fix: End and export `URLSession` spans for sessions whose delegate conforms only to `URLSessionDelegate` and not to `URLSessionTaskDelegate`, such as a delegate that only implements `urlSession(_:didReceive:completionHandler:)` for TLS pinning. The same applies to any session delegate that implements neither `urlSession(_:task:didCompleteWithError:)` nor `urlSession(_:task:didFinishCollecting:)`. The session delegate still receives every callback it implements.
* fix: Fix an `NSGenericException` crash ("Cannot set task delegate after resumption") when `resume()` is called again on a running `URLSessionTask` that has its own delegate. A second `resume()` also no longer replaces the task's span with a new one, which left the first span unended.
* fix: Instrument task delegates on tvOS 15. Previously they were only instrumented on tvOS 16 and later.

Task delegates require iOS 15, macOS 12, tvOS 15, or watchOS 8, so on earlier versions requests made through `URLSession.shared` still have no span ended.

## 2.7.0

* feat: Add `setURLSessionRequestFilter` to choose which requests Honeycomb's URLSession instrumentation traces, for example to keep a third-party SDK's traffic out of your traces.
* feat: Add `setURLSessionSpanNameProvider` to name `URLSession` spans something more useful than the HTTP method, such as the route being called.
* fix: Set the span status to error for `URLSession` responses with a status code of 400 or above, as the OpenTelemetry semantic conventions specify for HTTP clients. Previously only transport-level failures set an error status, so queries and triggers on error status will now count 4xx and 5xx responses.

## 2.6.0

* maint: update `opentelemetry-swift` and `opentelemetry-swift-core` to 2.5.1. Note that
  `opentelemetry-swift-core` 2.5.1 declares `swift-tools-version: 6.0`, so resolving this
  package now requires a Swift 6.0 / Xcode 16 or newer toolchain.

## 2.5.0

* fix: Fix an `unrecognized selector` crash when a `URLSessionTask` delegate does not implement `urlSession(_:task:didCompleteWithError:)`. This affects any screen using SwiftUI's `AsyncImage` on iOS 27.
* fix: Record transport-level failures (timeouts, refused connections, DNS failures) on `URLSession` client spans.

## 2.4.2

* maint: update to latest version of swift-nio and friends.

## 2.4.1

* fix: Default `otelUrlSessionInstrumentationEnabled` to `false` to avoid a crash during `Honeycomb.configure` caused by OpenTelemetry's `URLSessionInstrumentation` realizing ObjC classes concurrently. Honeycomb's own URLSession instrumentation remains the default.

## 2.4.0

* feat: Switch to using OpenTelemetry's SessionManager, rather than Honeycomb's.
* feat: Add options for using OpenTelemetry URLSession and MetricKit instrumentation instead of Honeycomb versions.
* maint: update to latest version of swift-nio and friends.

## 2.3.0

* fix: Update to use opentelemetry-swift 2.3.0

## 2.2.1

* fix: Fix crash caused by initializing CTTelephonyNetworkInfo on a background thread during MetricKit diagnostics. Initialization now happens safely on the main thread.
* feat: add `networkStatusTrackingEnabled` option to toggle collecting network status attributes

## 2.2.0

* feat: add device.manufacturer and device.model.name attributes

## 2.1.3

* fix: Make HoneycombNavigationPathSpanProcessor threadsafe.

## 2.1.2

* fix: Add session ID to log records.

## 2.1.1

* fix: Update to use otel-swift-core 2.1.1 and otel-swift 2.1.0.

## 2.1.0

* feat: Expose OpenTelemetry Resource as a public property.

## 2.0.0

* maint: Update to OpenTelemetry 2.x.
* maint: Remove Cocoapods support.
* fix: Add Objective-C alias for type.

## 0.0.16

* fix: Builder class is not extendable outside of package.

## 0.0.15

### New Features

* Make `HoneycombOptions` Builder class Objective-C friendly.
* Add Cocoapods support.

## 0.0.14

### New Features

* Include human-readable exception info in MetricKit crash logs.

### Fixes

* fix: Update `app.debug.buildUUID` attribute to `app.debug.build_uuid`.

## 0.0.13

### New Features

* Add new resource attributes with build and version information.

## 0.0.12

### New Features

* Add optional `severity` parameter to manual error-logging APIs.

### Fixes

* Change logging of `NSError` and Swift `Error` to match semantic conventions for _errors_, not _exceptions_.

## 0.0.11

### New Features

* `metrickit.diagnostic.crash` and `metrickit.diagnostic.hang` traces now include `stacktrace_json` attributes containing the raw (unsymbolicated) stacktrace supplied by the OS.
* Include semantic convention attributes for distro name and version.

## 0.0.10

### New Features

* Update to OpenTelemetry Swift 1.15.0.

## 0.0.9

### New Features

* Add `Honeycomb.currentSession()` method for getting the session ID.

## 0.0.8

### New Features

* Make API key optional when using a custom endpoint.

### Fixes

* NavigationStack root paths now get serialized as `/` instead of `[]`, even when using NavigationPath.
* Ensure navigation instrumention passes `prefix` param correctly.

## 0.0.7

### New Features

* Enhanced navigation instrumentation:
  * Now emits paired `NavigationTo` and `NavigationFrom` spans for better visibility into screen transitions and time spent on screens.
  * Now accepts optional `reason: String` param for tagging navigations.
  * Now accepts optional `prefix: String` param to allow clients to disambiguate between different NavigationStacks within a singular application.
  * Fix: NavigationStack root paths now get serialized as `/` instead of `[]`.
  * Fix: Navigation instrumentation now correctly identifies the `screen.name` attribute for paths, instead of using the full path.

### Fixes

* Wait for flush to avoid missed crash logs
* Add [UIDevice](https://developer.apple.com/documentation/uikit/uidevice) attributes to spans

## 0.0.6

### New Features

* Error logging API for manually logging exceptions.
* Add new options to enable/disable built-in auto-instrumentation.
* Uncaught exception handler to log crashes.
* Enable telemetry caching for offline support.
* Add network connection type attributes.
* Documentation added for propagating traces.
* feat: Add `setServiceVersion()` function to `HoneycombOptions` to allow clients to supply current application version.

### Fixes

* Update instrumentation names to use reverse url notation (`io.honeycomb.*`) instead of `@honeycombio/instrumentation-*` notation.
* Make session id management threadsafe.

## 0.0.5-alpha

### New Features

* Add a `setSpanProcessor()` function to `HoneycombOptions` builder to allow clients to supply custom span processors.

## 0.0.4-alpha

### Fixes

* Move `HoneycombSession` in `NotificationCenter` from being the sender to `userInfo`.

## 0.0.3-alpha (2025-02-11)

### New Features

* Update to OpenTelemetry Swift 1.12.1.
* Add deterministic sampler (configurable through the `sampleRate` option).
* Auto-instrumentation of navigation in UI Kit.
* Emit session.id using default SessionManager.
* Include `telemetry.sdk.language` and other default resource fields.

## 0.0.2-alpha (2024-12-20)

### New Features

* Update to OpenTelemetry Swift 1.10.1.
* Auto-instrumentation of URLSession.
* Auto-instrumentation of "clicks" and touch events in UI Kit.
* Manual instrumentation of SwiftUI navigation.
* Manual instrumentation of SwiftUI view rendering.
* Add baggage span processor.

## 0.0.1-alpha (2024-09-27)

Initial experimental release.

### New Features

* Easy configuration of OpenTelemetry SDK.
* Automatic MetricKit collection.
