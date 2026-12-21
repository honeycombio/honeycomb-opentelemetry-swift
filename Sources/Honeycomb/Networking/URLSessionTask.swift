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

                // In iOS 15+, it's possible to set a delegate for the task that overrides the delegate for the session.
                if #available(tvOS 16.0, iOS 15, macOS 12, watchOS 8, *) {
                    if self.delegate != nil {
                        self.delegate = ProxyURLSessionTaskDelegate(self.delegate)
                    } else if sessionHasNoDelegate {
                        // URLSession.shared, and sessions made before Honeycomb was configured,
                        // never went through the swizzled initializer, so no proxy would hear this
                        // task finish. A task delegate is the only way left to end its span.
                        self.delegate = ProxyURLSessionTaskDelegate(nil)
                    }
                }
            }
        }

        // Because the methods were swapped, this calls the original method.
        return _instrumented_resume()
    }

    /// True if the session that made this task has no delegate.
    ///
    /// URLSessionTask has no public property for its session, so this reads the private `session`
    /// key, as opentelemetry-swift's URLSession instrumentation also does. It checks for the getter
    /// first, because reading a key that doesn't exist raises an exception, and assumes the session
    /// has a delegate if the getter is gone.
    private var sessionHasNoDelegate: Bool {
        guard responds(to: NSSelectorFromString("session")) else {
            return false
        }
        return (value(forKey: "session") as? URLSession)?.delegate == nil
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
