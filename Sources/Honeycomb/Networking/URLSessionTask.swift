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
        if let request = self.originalRequest {
            if shouldInstrument(request) {
                let span = createSpan(from: request)

                ProxyURLSessionTaskDelegate.setSpan(span, for: self)

                // Task delegates require iOS 15 or later.
                if #available(tvOS 16.0, iOS 15, macOS 12, watchOS 8, *), needsTaskProxy {
                    // The proxy ends the span and forwards calls to the task's existing
                    // delegate, if there is one.
                    self.delegate = ProxyURLSessionTaskDelegate(self.delegate)
                }
            }
        }

        // Because the methods were swapped, this calls the original method.
        return _instrumented_resume()
    }

    /// Whether to set a `ProxyURLSessionTaskDelegate` as this task's delegate.
    ///
    /// URLSession sends task callbacks to the task delegate if it implements them, and otherwise
    /// to the session delegate. The span is ended in one of these callbacks, so the proxy has to
    /// be the delegate that receives them:
    ///
    /// - Task has a delegate: the task delegate receives the callbacks, so it is wrapped in a
    ///   proxy.
    /// - Task has no delegate, session has one: the session delegate receives the callbacks.
    ///   Sessions created after `Honeycomb.configure` already have a proxy as their delegate,
    ///   from the swizzled initializer. A proxy on the task would also stop the app's session
    ///   delegate from receiving these callbacks, so none is set.
    /// - Neither has a delegate: no proxy receives the callbacks, and the span is never ended.
    ///   This is the case for `URLSession.shared` and for sessions created without a delegate
    ///   before `Honeycomb.configure`. These tasks get a proxy as their delegate.
    ///
    /// Two cases never get a proxy, because URLSession raises an exception when the task delegate
    /// is set:
    ///
    /// - The task delegate is already a proxy. This happens when `resume()` is called again on a
    ///   running task, and URLSession does not allow the delegate to change after the first
    ///   `resume()`.
    /// - The session is a background session, which does not support task delegates.
    ///
    /// Sessions created with a delegate before `Honeycomb.configure` have no proxy, and their
    /// spans are still not ended.
    @available(tvOS 16.0, iOS 15, macOS 12, watchOS 8, *)
    var needsTaskProxy: Bool {
        if delegate is ProxyURLSessionTaskDelegate {
            return false
        }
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
        return session.delegate == nil && session.configuration.identifier == nil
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
