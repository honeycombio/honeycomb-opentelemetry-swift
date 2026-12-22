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

                // Task delegates require iOS 15 or later. Earlier versions rely on the proxy that
                // the swizzled URLSession initializer sets as the session delegate.
                if #available(tvOS 16.0, iOS 15, macOS 12, watchOS 8, *),
                    !(self.delegate is ProxyURLSessionTaskDelegate)
                {
                    // Every task gets a proxy, so that its span is ended even when its session has
                    // no proxy, such as URLSession.shared or a session created before configure.
                    // The proxy forwards calls to the task's existing delegate, or to the session
                    // delegate if the task has none.
                    self.delegate = ProxyURLSessionTaskDelegate(
                        self.delegate,
                        forwardsToSessionDelegate: true
                    )
                }
            }
        }

        // Because the methods were swapped, this calls the original method.
        return _instrumented_resume()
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
