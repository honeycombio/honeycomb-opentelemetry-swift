import Foundation
import OpenTelemetryApi

/// Returns true if this HTTP request is from our SDK itself, so that we don't recursively capture
/// our own requests.
private func isOTLPRequest(_ request: URLRequest) -> Bool {
    // Just check for the OTLP version header that's always set.
    if let headers = request.allHTTPHeaderFields {
        for (key, _) in headers {
            if key == "x-otlp-version" {
                return true
            }
        }
    }
    return false
}

/// Returns true if this request should get a span: not one of our own, and allowed by the app's
/// request filter, if it set one.
internal func shouldInstrument(_ request: URLRequest) -> Bool {
    return !isOTLPRequest(request) && (urlSessionRequestFilter?(request) ?? true)
}

extension URLSessionTask {
    // A replacement for URLSessionTask.resume(), which captures the start of any network request.
    // swift-format-ignore
    @objc func _instrumented_resume() {
        if let request = self.originalRequest, isFirstResume {
            if shouldInstrument(request) {
                let span = createSpan(from: request)

                ProxyURLSessionTaskDelegate.setSpan(span, for: self)

                // Task delegates require iOS 15 or later.
                if #available(tvOS 15, iOS 15, macOS 12, watchOS 8, *), needsTaskProxy {
                    // The proxy ends the span and forwards calls to the task's existing
                    // delegate, if there is one.
                    self.delegate = ProxyURLSessionTaskDelegate(self.delegate)
                }
            }
        }

        // Because the methods were swapped, this calls the original method.
        return _instrumented_resume()
    }

    /// Whether this is the first `resume()` of the task, so that it has no span yet.
    ///
    /// `resume()` is also called on a task that is running, on one that was suspended after it
    /// started, and on one that has completed or was cancelled. A new span would replace the span
    /// that is in progress, which is then never ended, or would never be ended itself. URLSession
    /// also raises an exception if the task delegate is set after the first `resume()`.
    private var isFirstResume: Bool {
        state == .suspended && ProxyURLSessionTaskDelegate.getSpan(for: self) == nil
    }

    /// Whether to set a `ProxyURLSessionTaskDelegate` as this task's delegate.
    ///
    /// The span is ended in `urlSession(_:task:didFinishCollecting:)` or
    /// `urlSession(_:task:didCompleteWithError:)`. URLSession calls a task callback on the task
    /// delegate if the task delegate implements it, and otherwise on the session delegate. So a
    /// task gets a proxy unless its session delegate already implements one of these callbacks:
    ///
    /// - Task has a delegate: the task delegate is wrapped in a proxy, which ends the span and
    ///   forwards the callbacks to it.
    /// - Session delegate implements one of the callbacks: no proxy is set. Sessions created after
    ///   `Honeycomb.configure` with no delegate or with a `URLSessionTaskDelegate` have a proxy as
    ///   their delegate, from the swizzled initializer, and that proxy ends the span. A task proxy
    ///   would also stop the app's session delegate from receiving the callbacks it implements.
    ///   Sessions created before `Honeycomb.configure` with such a delegate have no proxy, and
    ///   their spans are still not ended.
    /// - Session has no delegate, or a delegate that implements neither callback: the task gets a
    ///   proxy, which wraps no delegate and implements only those two callbacks, so the session
    ///   delegate still receives every callback it implements. This is the case for
    ///   `URLSession.shared`, for sessions created without a delegate before `Honeycomb.configure`,
    ///   and for session delegates that conform only to `URLSessionDelegate`, which the swizzled
    ///   initializer does not wrap.
    ///
    /// Tasks in a background session never get a proxy, because background sessions do not
    /// support task delegates, and URLSession raises an exception if one is set.
    @available(tvOS 15, iOS 15, macOS 12, watchOS 8, *)
    var needsTaskProxy: Bool {
        if delegate != nil {
            return true
        }
        // URLSessionTask has no public property for its session. This reads the private
        // `session` key, as opentelemetry-swift's URLSession instrumentation does. Reading a
        // missing key raises an exception, so the getter is checked first. Without it, no proxy
        // is set, which is the 2.7.0 behavior.
        guard responds(to: NSSelectorFromString("session")),
            let session = value(forKey: "session") as? URLSession
        else {
            return false
        }
        // Only background sessions have an identifier.
        guard session.configuration.identifier == nil else {
            return false
        }
        guard let sessionDelegate = session.delegate else {
            return true
        }
        let sessionDelegateImplementsEndCallback =
            sessionDelegate.responds(
                to: #selector(URLSessionTaskDelegate.urlSession(_:task:didFinishCollecting:))
            )
            || sessionDelegate.responds(
                to: #selector(URLSessionTaskDelegate.urlSession(_:task:didCompleteWithError:))
            )
        return !sessionDelegateImplementsEndCallback
    }

    static func swizzle() {
        let resumeSelector = #selector(URLSessionTask.resume)
        let instrumentedResumeSelector = #selector(URLSessionTask._instrumented_resume)
        let resumeMethod = class_getInstanceMethod(self, resumeSelector)
        let instrumentedResumeMethod = class_getInstanceMethod(self, instrumentedResumeSelector)
        method_exchangeImplementations(
            resumeMethod!,
            instrumentedResumeMethod!
        )
    }
}
