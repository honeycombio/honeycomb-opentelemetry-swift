import Foundation
import OpenTelemetryApi
import OpenTelemetrySdk
import XCTest

@testable import Honeycomb

/// A task delegate that implements some optional methods but not
/// urlSession(_:task:didCompleteWithError:).
///
/// This is the shape of SwiftUI's AsyncImageDownloader on iOS 27, which attaches itself as a
/// per-task delegate. See ONCALL-4996.
private class PartialTaskDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didFinishCollecting metrics: URLSessionTaskMetrics
    ) {}

    // A method the proxy does not implement itself, so it has to be forwarded.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        completionHandler(.performDefaultHandling, nil)
    }
}

/// A task delegate that implements didCompleteWithError, to check that forwarding still happens.
private class CompletingTaskDelegate: NSObject, URLSessionTaskDelegate {
    var receivedCompletion = false

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        receivedCompletion = true
    }
}

/// Conforms only to URLSessionDelegate, as TLS pinning code often does, so the swizzled initializer
/// can't wrap it in a proxy.
private class PlainSessionDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        completionHandler(.performDefaultHandling, nil)
    }
}

/// Collects exported spans under a lock. SimpleSpanProcessor exports on the URLSession delegate
/// queue while the test polls from the main run loop, and InMemoryExporter's array is unguarded.
private final class LockedExporter: SpanExporter {
    private let lock = NSLock()
    private var exported: [SpanData] = []

    func spans() -> [SpanData] {
        lock.lock()
        defer { lock.unlock() }
        return exported
    }

    func export(spans: [SpanData], explicitTimeout: TimeInterval? = nil) -> SpanExporterResultCode {
        lock.lock()
        defer { lock.unlock() }
        exported.append(contentsOf: spans)
        return .success
    }

    func flush(explicitTimeout: TimeInterval? = nil) -> SpanExporterResultCode { .success }
    func shutdown(explicitTimeout: TimeInterval? = nil) {}
}

final class ProxyURLSessionTaskDelegateTests: XCTestCase {
    // The selectors URLSession may send to a task delegate. If responds(to:) claims one of these
    // but nothing in the forwarding chain implements it, the ObjC runtime traps with
    // "unrecognized selector" and the app dies.
    private let taskDelegateSelectors: [Selector] = [
        #selector(URLSessionTaskDelegate.urlSession(_:task:didCompleteWithError:)),
        #selector(URLSessionTaskDelegate.urlSession(_:task:didFinishCollecting:)),
        #selector(
            URLSessionTaskDelegate.urlSession(
                _:
                task:
                willPerformHTTPRedirection:
                newRequest:
                completionHandler:
            )
        ),
        #selector(URLSessionTaskDelegate.urlSession(_:task:didReceive:completionHandler:)),
        #selector(URLSessionTaskDelegate.urlSession(_:task:needNewBodyStream:)),
        #selector(URLSessionTaskDelegate.urlSession(_:taskIsWaitingForConnectivity:)),
        #selector(
            URLSessionDataDelegate.urlSession(_:dataTask:didReceive:)
                as (URLSessionDataDelegate) -> ((URLSession, URLSessionDataTask, Data) -> Void)?
        ),
        #selector(URLSessionDelegate.urlSession(_:didBecomeInvalidWithError:)),
    ]

    /// Whatever responds(to:) claims must actually be reachable, either on the proxy itself or on
    /// the delegate it wraps. Anything else is a crash waiting to happen.
    private func assertClaimsAreHonest(
        _ proxy: ProxyURLSessionTaskDelegate,
        wrapped: NSObject?,
        _ message: String
    ) {
        for selector in taskDelegateSelectors {
            guard proxy.responds(to: selector) else { continue }

            let implementedByProxy =
                class_getInstanceMethod(type(of: proxy), selector) != nil
            let implementedByWrapped = wrapped?.responds(to: selector) ?? false

            XCTAssertTrue(
                implementedByProxy || implementedByWrapped,
                """
                \(message): responds(to: \(NSStringFromSelector(selector))) is true, but neither \
                the proxy nor its wrapped delegate implements it. This traps at runtime.
                """
            )
        }
    }

    func testDoesNotClaimUnimplementedSelectorsWhenWrappingNil() {
        let proxy = ProxyURLSessionTaskDelegate(nil)
        assertClaimsAreHonest(proxy, wrapped: nil, "wrapping nil")
    }

    func testDoesNotClaimUnimplementedSelectorsWhenWrappingPartialDelegate() {
        let wrapped = PartialTaskDelegate()
        let proxy = ProxyURLSessionTaskDelegate(wrapped)
        assertClaimsAreHonest(proxy, wrapped: wrapped, "wrapping a partial delegate")
    }

    /// The specific crash from ONCALL-4996: the proxy must implement didCompleteWithError itself
    /// rather than advertising it and forwarding to a delegate that can't handle it.
    func testImplementsDidCompleteWithError() {
        let selector = #selector(URLSessionTaskDelegate.urlSession(_:task:didCompleteWithError:))

        XCTAssertNotNil(
            class_getInstanceMethod(ProxyURLSessionTaskDelegate.self, selector),
            "the proxy must implement didCompleteWithError, not just claim it"
        )
        XCTAssertTrue(ProxyURLSessionTaskDelegate(nil).responds(to: selector))
        XCTAssertTrue(ProxyURLSessionTaskDelegate(PartialTaskDelegate()).responds(to: selector))
    }

    /// forwardingTarget must never hand back a delegate that can't handle the selector, because
    /// that reaches the end of the forwarding chain and traps.
    func testForwardingTargetOnlyReturnsDelegatesThatRespond() {
        let selector = #selector(URLSessionTaskDelegate.urlSession(_:task:needNewBodyStream:))

        XCTAssertNil(ProxyURLSessionTaskDelegate(nil).forwardingTarget(for: selector))
        XCTAssertNil(
            ProxyURLSessionTaskDelegate(PartialTaskDelegate()).forwardingTarget(for: selector)
        )
    }

    /// Methods the wrapped delegate does implement, but the proxy does not, must still reach it.
    func testStillForwardsToDelegatesThatRespond() {
        let selector = #selector(
            URLSessionTaskDelegate.urlSession(_:task:didReceive:completionHandler:)
        )
        let wrapped = PartialTaskDelegate()
        let proxy = ProxyURLSessionTaskDelegate(wrapped)

        XCTAssertNil(
            class_getInstanceMethod(ProxyURLSessionTaskDelegate.self, selector),
            "precondition: the proxy must not implement this itself, or nothing is forwarded"
        )
        XCTAssertTrue(proxy.responds(to: selector))
        XCTAssertIdentical(proxy.forwardingTarget(for: selector) as? NSObject, wrapped)
    }

    /// A wrapped delegate that implements didCompleteWithError must still be called.
    func testForwardsDidCompleteWithErrorToWrappedDelegate() {
        let wrapped = CompletingTaskDelegate()
        let proxy = ProxyURLSessionTaskDelegate(wrapped)
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL(string: "https://example.com")!)

        proxy.urlSession(session, task: task, didCompleteWithError: nil)

        XCTAssertTrue(wrapped.receivedCompletion)
        session.invalidateAndCancel()
    }
}

/// Tests that drive a real URLSession against a port nothing is listening on, to check what the
/// proxy records for requests that fail below the HTTP layer.
///
/// These use a loopback address rather than an unresolvable hostname so they don't depend on DNS,
/// and port 1 because binding it requires root, so nothing will be there.
final class ProxyURLSessionTaskDelegateErrorTests: XCTestCase {
    private let unreachable = URL(string: "http://127.0.0.1:1/")!

    private var exporter: LockedExporter!
    private var previousTracerProvider: TracerProvider?

    /// The provider is registered globally rather than just used locally because these tests have
    /// to keep working when they run after anything that calls Honeycomb.configure. That swizzles
    /// URLSessionTask.resume for the rest of the process. _instrumented_resume then keeps the span
    /// set here, because the task already has one, but a globally registered provider keeps these
    /// tests independent of whether the swizzle is installed.
    override func setUp() {
        super.setUp()
        exporter = LockedExporter()
        previousTracerProvider = OpenTelemetry.instance.tracerProvider
        OpenTelemetry.registerTracerProvider(
            tracerProvider: TracerProviderBuilder()
                .add(spanProcessor: SimpleSpanProcessor(spanExporter: exporter))
                .build()
        )
    }

    /// Puts the previous provider back, so later tests aren't left writing to a discarded exporter.
    override func tearDown() {
        if let previousTracerProvider {
            OpenTelemetry.registerTracerProvider(tracerProvider: previousTracerProvider)
        }
        previousTracerProvider = nil
        exporter = nil
        super.tearDown()
    }

    /// The exported span for a request to `unreachable`, if it has been exported yet.
    ///
    /// Matched on the URL rather than taken as the first export, because instrumentation left
    /// installed by an earlier test class can export unrelated spans to this exporter too.
    private func exportedSpanForUnreachable() -> SpanData? {
        exporter.spans()
            .first {
                $0.attributes[SemanticAttributes.urlFull.rawValue]
                    == AttributeValue.string(unreachable.absoluteString)
            }
    }

    /// Starts a task the way _instrumented_resume does, and waits for the proxy to end its span.
    private func exportedSpan(
        for makeTask: (URLSession, URLRequest) -> URLSessionTask
    ) throws -> SpanData {
        let session = URLSession(
            configuration: .ephemeral,
            delegate: ProxyURLSessionTaskDelegate(nil),
            delegateQueue: nil
        )
        defer { session.invalidateAndCancel() }

        let request = URLRequest(url: unreachable)
        let task = makeTask(session, request)
        ProxyURLSessionTaskDelegate.setSpan(createSpan(from: request), for: task)
        task.resume()

        let exported = expectation(description: "span exported")
        let poll = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) {
            [weak self] timer in
            if self?.exportedSpanForUnreachable() != nil {
                timer.invalidate()
                exported.fulfill()
            }
        }
        defer { poll.invalidate() }
        wait(for: [exported], timeout: 10)

        return try XCTUnwrap(exportedSpanForUnreachable())
    }

    private func assertRecordsConnectionFailure(_ span: SpanData, _ message: String) {
        guard case .error = span.status else {
            return XCTFail("\(message): span status is \(span.status), expected .error")
        }
        guard case .string(let errorType)? = span.attributes["error.type"] else {
            return XCTFail("\(message): error.type is missing")
        }
        XCTAssertTrue(
            errorType.hasPrefix("\(NSURLErrorDomain)."),
            "\(message): error.type is \(errorType)"
        )
        XCTAssertEqual(
            span.attributes["nserror.domain"],
            AttributeValue.string(NSURLErrorDomain),
            message
        )
        XCTAssertNotEqual(span.attributes["nserror.code"], AttributeValue.int(0), message)
    }

    /// A delegate-driven task gets didCompleteWithError, which is handed the error directly.
    func testRecordsErrorForDelegateDrivenTask() throws {
        let span = try exportedSpan { session, request in
            session.dataTask(with: request)
        }
        assertRecordsConnectionFailure(span, "delegate-driven task")
    }

    /// A task with a completion handler never gets didCompleteWithError, so the span is ended by
    /// didFinishCollecting, which has to read task.error instead. This test exists to confirm that
    /// task.error is already populated at that point.
    func testRecordsErrorForCompletionHandlerTask() throws {
        let span = try exportedSpan { session, request in
            session.dataTask(with: request) { _, _, _ in }
        }
        assertRecordsConnectionFailure(span, "completion-handler task")
    }

    /// Cancellation is not a failure. SwiftUI cancels image loads whenever a view scrolls
    /// offscreen, so recording these as errors would swamp the real ones.
    ///
    /// The error is delivered to the delegate directly rather than by cancelling a live task,
    /// so that the test doesn't race the connection.
    func testDoesNotRecordErrorForCancelledTask() throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: unreachable)

        // Built from a tracer of its own rather than createSpan, so this doesn't depend on the
        // process-global TracerProvider that other test classes replace.
        let span = TracerProviderBuilder().build()
            .get(instrumentationName: "test", instrumentationVersion: nil)
            .spanBuilder(spanName: "GET")
            .startSpan()
        ProxyURLSessionTaskDelegate.setSpan(span, for: task)

        ProxyURLSessionTaskDelegate(nil)
            .urlSession(
                session,
                task: task,
                didCompleteWithError: NSError(
                    domain: NSURLErrorDomain,
                    code: NSURLErrorCancelled,
                    userInfo: nil
                )
            )

        let data = try XCTUnwrap((span as? ReadableSpan)?.toSpanData())
        XCTAssertTrue(data.hasEnded, "cancelled task: span was not ended")
        if case .error = data.status {
            XCTFail("cancelled task: span status is \(data.status), expected no error")
        }
        XCTAssertNil(data.attributes["error.type"])
    }
}

/// Tests of the swizzled URLSessionTask.resume(), on tasks that fail to connect to a port nothing
/// is listening on, as in ProxyURLSessionTaskDelegateErrorTests.
@available(tvOS 15, iOS 15, macOS 12, watchOS 8, *)
final class URLSessionTaskResumeTests: XCTestCase {
    private var exporter: LockedExporter!
    private var previousTracerProvider: TracerProvider?

    /// Installs the swizzles unless an earlier test did, for example by calling Honeycomb.configure.
    /// installNetworkInstrumentation exchanges method implementations, so calling it a second time
    /// would undo the first call.
    override func setUpWithError() throws {
        try super.setUpWithError()
        let probe = URLSession(configuration: .ephemeral)
        let installed = probe.delegate is ProxyURLSessionTaskDelegate
        probe.invalidateAndCancel()
        if !installed {
            installNetworkInstrumentation(
                options: try HoneycombOptions.Builder().setAPIKey("test-key").build()
            )
        }

        exporter = LockedExporter()
        previousTracerProvider = OpenTelemetry.instance.tracerProvider
        OpenTelemetry.registerTracerProvider(
            tracerProvider: TracerProviderBuilder()
                .add(spanProcessor: SimpleSpanProcessor(spanExporter: exporter))
                .build()
        )
    }

    override func tearDown() {
        if let previousTracerProvider {
            OpenTelemetry.registerTracerProvider(tracerProvider: previousTracerProvider)
        }
        previousTracerProvider = nil
        exporter = nil
        super.tearDown()
    }

    /// A session made by Foundation's own initializer, with no proxy as its delegate, like a session
    /// created before Honeycomb.configure. The swizzle is installed, so _init calls the original.
    private func sessionWithoutProxy(
        _ configuration: URLSessionConfiguration,
        delegate: URLSessionDelegate? = nil
    ) -> URLSession {
        URLSession._init(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    private func exportedSpans(for url: URL) -> [SpanData] {
        exporter.spans()
            .filter {
                $0.attributes[SemanticAttributes.urlFull.rawValue]
                    == AttributeValue.string(url.absoluteString)
            }
    }

    /// Waits until a span for the URL is exported, then returns all spans for it.
    private func waitForSpans(for url: URL) -> [SpanData] {
        let exported = expectation(description: "span exported")
        let poll = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) {
            [weak self] timer in
            if self?.exportedSpans(for: url).isEmpty == false {
                timer.invalidate()
                exported.fulfill()
            }
        }
        defer { poll.invalidate() }
        wait(for: [exported], timeout: 10)
        return exportedSpans(for: url)
    }

    /// The bug from AGENTO-836: URLSession.shared has no delegate, so without a proxy on the task
    /// its span is never ended or exported.
    func testEndsSpanForSharedSessionTask() {
        let url = URL(string: "http://127.0.0.1:1/shared")!
        URLSession.shared.dataTask(with: url) { _, _, _ in }.resume()

        XCTAssertEqual(waitForSpans(for: url).count, 1)
    }

    /// A session delegate that conforms only to URLSessionDelegate is not wrapped in a proxy, and it
    /// doesn't implement the callbacks that end the span, so the task needs a proxy.
    func testEndsSpanForSessionWithPlainSessionDelegate() {
        let url = URL(string: "http://127.0.0.1:1/plain-session-delegate")!
        let session = URLSession(
            configuration: .ephemeral,
            delegate: PlainSessionDelegate(),
            delegateQueue: nil
        )
        defer { session.finishTasksAndInvalidate() }
        session.dataTask(with: url) { _, _, _ in }.resume()

        XCTAssertEqual(waitForSpans(for: url).count, 1)
    }

    /// Calling resume() on a running task must not set the task delegate again, which raises
    /// "Cannot set task delegate after resumption", and must not start a second span.
    func testSecondResumeOfRunningTaskKeepsOneSpan() throws {
        let url = URL(string: "http://127.0.0.1:1/resumed-twice")!
        let task = URLSession.shared.dataTask(with: url) { _, _, _ in }
        task.delegate = CompletingTaskDelegate()
        task.resume()
        let betweenResumes = Date()
        task.resume()

        let spans = waitForSpans(for: url)
        XCTAssertEqual(spans.count, 1)
        // A span started by the second resume() would replace the first, which is never ended.
        XCTAssertLessThanOrEqual(try XCTUnwrap(spans.first).startTime, betweenResumes)
    }

    /// Which tasks resume() sets a proxy on. Setting one where the session delegate receives the
    /// callbacks stops the app's session delegate from receiving them, and setting one on a task in
    /// a background session raises an exception.
    func testNeedsTaskProxy() {
        let url = URL(string: "https://example.com")!

        XCTAssertTrue(
            URLSession.shared.dataTask(with: url).needsTaskProxy,
            "URLSession.shared, no task delegate"
        )

        let taskWithDelegate = URLSession.shared.dataTask(with: url)
        taskWithDelegate.delegate = CompletingTaskDelegate()
        XCTAssertTrue(taskWithDelegate.needsTaskProxy, "task with its own delegate")

        let proxiedSession = URLSession(configuration: .ephemeral)
        defer { proxiedSession.invalidateAndCancel() }
        XCTAssertFalse(proxiedSession.dataTask(with: url).needsTaskProxy, "session with a proxy")

        let completingSession = sessionWithoutProxy(.ephemeral, delegate: CompletingTaskDelegate())
        defer { completingSession.invalidateAndCancel() }
        XCTAssertFalse(
            completingSession.dataTask(with: url).needsTaskProxy,
            "session delegate that implements didCompleteWithError"
        )

        let backgroundSession = sessionWithoutProxy(
            .background(withIdentifier: "io.honeycomb.tests.\(UUID().uuidString)")
        )
        defer { backgroundSession.invalidateAndCancel() }
        XCTAssertNil(backgroundSession.delegate, "precondition: background session has no delegate")
        XCTAssertFalse(
            backgroundSession.downloadTask(with: url).needsTaskProxy,
            "background session"
        )
    }
}
