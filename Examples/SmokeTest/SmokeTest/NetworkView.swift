import Foundation
import OpenTelemetryApi
import SwiftUI
import UIKit

private enum RequestType {
    case dataTask
    case uploadTask
    case downloadTask
}

// To fully test network auto-instrumentation, there are several different parameters to adjust.
private class NetworkRequestSpec: ObservableObject, CustomStringConvertible {
    @Published var address: String = "http://localhost:1080/simple-api"

    /// The subtype of URLSessionTask to use.
    @Published var requestType: RequestType = .dataTask

    /// Whether to use an async method instead of the callback methods.
    /// The async methods have a different internal implementation.
    @Published var useAsync: Bool = false

    /// Whether to pass in a URLRequest, rather than a URL.
    @Published var useRequestObject: Bool = false

    /// Whether to use a delegate attacked directly to the URLSessionTask.
    @Published var useTaskDelegate: Bool = false

    /// Whether to attach a delegate to the URLSession.
    @Published var useSessionDelegate: Bool = false

    /// Whether to use URLSession.shared, which Foundation creates without the initializer that the
    /// instrumentation swizzles. Takes precedence over useSessionDelegate, since the shared session
    /// can't have a delegate.
    @Published var useSharedSession: Bool = false

    /// Whether to use a session created without a delegate before Honeycomb.configure, which also
    /// bypasses the swizzled initializer. Takes precedence over useSessionDelegate.
    @Published var usePreConfigureSession: Bool = false

    /// Whether to attach a delegate that conforms only to URLSessionDelegate, not to
    /// URLSessionTaskDelegate, as TLS pinning code often does. The swizzled initializer can't wrap
    /// it in a proxy. Takes precedence over useSessionDelegate.
    @Published var usePlainSessionDelegate: Bool = false

    /// A descriptor to help us verify we are testing the config we intend to.
    var description: String {
        let typeStr =
            switch requestType {
            case .dataTask:
                "data"
            case .uploadTask:
                "upload"
            case .downloadTask:
                "download"
            }

        let asyncStr = useAsync ? "async" : "callback"
        let requestStr = useRequestObject ? "obj" : "url"
        let taskStr = useTaskDelegate ? "-task" : ""
        let sessionStr = useSessionDelegate ? "-session" : ""
        let sharedStr = useSharedSession ? "-shared" : ""
        let preConfigureStr = usePreConfigureSession ? "-preconfigure" : ""
        let plainSessionStr = usePlainSessionDelegate ? "-plainsession" : ""

        return
            "\(typeStr)-\(asyncStr)-\(requestStr)\(taskStr)\(sessionStr)\(sharedStr)\(preConfigureStr)\(plainSessionStr)"
    }
}

// Our instrumention futzes with the request delegates, so it's good to test that delegates set by
// the app developer still work.
var taskDelegate = SmokeTestSessionTaskDelegate()
var sessionDelegate = SmokeTestSessionTaskDelegate()

// A simple delegate that just records whether it got called.
class SmokeTestSessionTaskDelegate: NSObject, URLSessionTaskDelegate {
    var wasCalled: Bool = false

    /// This method is implemented to test the proxy forwarding a method it doesn't override.
    @available(iOS 16.0, *)
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
    }

    @available(iOS 10.0, *)
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didFinishCollecting metrics: URLSessionTaskMetrics
    ) {
        self.wasCalled = true
    }
}

/// A delegate that conforms only to URLSessionDelegate and handles authentication challenges for the
/// whole session, as TLS pinning code does.
class SmokeTestPlainSessionDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        completionHandler(.performDefaultHandling, nil)
    }
}

var plainSessionDelegate = SmokeTestPlainSessionDelegate()

/// A session created without a delegate before Honeycomb.configure. SmokeTestApp calls
/// createPreConfigureSession before it calls configure.
private var preConfigureSession: URLSession? = nil

func createPreConfigureSession() {
    preConfigureSession = createSession(useSessionDelegate: false)
}

private func session(for requestSpec: NetworkRequestSpec) -> URLSession {
    if requestSpec.useSharedSession {
        return URLSession.shared
    }
    if requestSpec.usePreConfigureSession {
        return preConfigureSession!
    }
    if requestSpec.usePlainSessionDelegate {
        return URLSession(
            configuration: URLSessionConfiguration.default,
            delegate: plainSessionDelegate,
            delegateQueue: OperationQueue.main
        )
    }
    return createSession(useSessionDelegate: requestSpec.useSessionDelegate)
}

private func createSession(useSessionDelegate: Bool) -> URLSession {
    return if useSessionDelegate {
        URLSession(
            configuration: URLSessionConfiguration.default,
            delegate: sessionDelegate,
            delegateQueue: OperationQueue.main
        )
    } else {
        URLSession(configuration: URLSessionConfiguration.default)
    }
}

private func summarize(response: URLResponse?, error: (any Error)?) -> String {
    if let error = error {
        return "error: \(error)"
    }
    guard let httpResponse = response as? HTTPURLResponse else {
        return "error: response is not an http response"
    }
    let summary = "\(httpResponse.statusCode)"
    return summary
}

/// Method to do a network request with the given spec and return a summary of the response.
private func doNetworkRequest(_ requestSpec: NetworkRequestSpec) async -> String {
    guard let url = URL(string: requestSpec.address) else {
        return "invalid url"
    }
    let session = session(for: requestSpec)
    let request = URLRequest(url: url)

    do {
        switch requestSpec.requestType {
        case .dataTask:
            switch requestSpec.useAsync {
            case true:
                let (_, response) =
                    switch requestSpec.useRequestObject {
                    case true:
                        switch requestSpec.useTaskDelegate {
                        case true:
                            try await session.data(for: request, delegate: taskDelegate)
                        case false:
                            try await session.data(for: request)
                        }
                    case false:
                        switch requestSpec.useTaskDelegate {
                        case true:
                            try await session.data(from: url, delegate: taskDelegate)
                        case false:
                            try await session.data(from: url)
                        }
                    }
                return summarize(response: response, error: nil)
            case false:
                return await withCheckedContinuation { continuation in
                    let callback = {
                        @Sendable (data: Data?, response: URLResponse?, error: Error?) in
                        let summary = summarize(response: response, error: error)
                        continuation.resume(returning: summary)
                    }
                    let task =
                        switch requestSpec.useRequestObject {
                        case true:
                            session.dataTask(with: request, completionHandler: callback)
                        case false:
                            session.dataTask(with: url, completionHandler: callback)
                        }
                    if requestSpec.useTaskDelegate {
                        task.delegate = taskDelegate
                    }
                    task.resume()
                }
            }
        case .downloadTask:
            switch requestSpec.useAsync {
            case true:
                let (_, response) =
                    switch requestSpec.useRequestObject {
                    case true:
                        switch requestSpec.useTaskDelegate {
                        case true:
                            try await session.download(for: request, delegate: taskDelegate)
                        case false:
                            try await session.download(for: request)
                        }
                    case false:
                        switch requestSpec.useTaskDelegate {
                        case true:
                            try await session.download(from: url, delegate: taskDelegate)
                        case false:
                            try await session.download(from: url)
                        }
                    }
                return summarize(response: response, error: nil)
            case false:
                return await withCheckedContinuation { continuation in
                    let callback = { @Sendable (url: URL?, response: URLResponse?, error: Error?) in
                        let summary = summarize(response: response, error: error)
                        continuation.resume(returning: summary)
                    }
                    let task =
                        switch requestSpec.useRequestObject {
                        case true:
                            session.downloadTask(with: request, completionHandler: callback)
                        case false:
                            session.downloadTask(with: url, completionHandler: callback)
                        }
                    if requestSpec.useTaskDelegate {
                        task.delegate = taskDelegate
                    }
                    task.resume()
                }
            }

        case .uploadTask:
            switch requestSpec.useRequestObject {
            case false:
                return "upload with URL unsupported"
            case true:
                let dataToUpload = Data()
                switch requestSpec.useAsync {
                case true:
                    let (_, response) =
                        switch requestSpec.useTaskDelegate {
                        case true:
                            try await session.upload(
                                for: request,
                                from: dataToUpload,
                                delegate: taskDelegate
                            )
                        case false:
                            try await session.upload(for: request, from: dataToUpload)
                        }
                    return summarize(response: response, error: nil)
                case false:
                    return await withCheckedContinuation { continuation in
                        let callback = {
                            @Sendable (data: Data?, response: URLResponse?, error: Error?) in
                            let summary = summarize(response: response, error: error)
                            continuation.resume(returning: summary)
                        }
                        let task = session.uploadTask(
                            with: request,
                            from: dataToUpload,
                            completionHandler: callback
                        )
                        if requestSpec.useTaskDelegate {
                            task.delegate = taskDelegate
                        }
                        task.resume()
                    }
                }
            }
        }
    } catch {
        return summarize(response: nil, error: error)
    }
}

/// Sends one request each to a path that the request filter rejects, a path that the span name
/// provider renames, and a path that answers with a 500. Returns their status codes in that order.
///
/// See SmokeTestApp for the filter and the name provider, and smoke-e2e.bats for the spans expected.
func doFilterNameAndErrorRequests() async -> String {
    let session = createSession(useSessionDelegate: false)
    var summaries: [String] = []
    for path in ["filtered-api", "named-api/42", "error-api"] {
        let url = URL(string: "http://localhost:1080/\(path)")!
        do {
            let (_, response) = try await session.data(from: url)
            summaries.append(summarize(response: response, error: nil))
        } catch {
            summaries.append(summarize(response: nil, error: error))
        }
    }
    return summaries.joined(separator: " ")
}

struct NetworkView: SwiftUI.View {
    @StateObject private var request = NetworkRequestSpec()
    @State private var responseSummary = ""
    @State private var taskDelegateCalled = false
    @State private var sessionDelegateCalled = false

    var body: some SwiftUI.View {
        VStack(
            alignment: .center,
            spacing: 10.0
        ) {
            Image(systemName: "globe")
                .imageScale(.large)
                .foregroundStyle(.tint)

            Text("Network Playground")

            TextField("address", text: $request.address)

            Picker("Request type", selection: $request.requestType) {
                Text("Data").tag(RequestType.dataTask)
                Text("Upload").tag(RequestType.uploadTask)
                Text("Download").tag(RequestType.downloadTask)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("requestType")

            Toggle(isOn: $request.useAsync) {
                Text("Use async function")
            }
            .accessibilityIdentifier("useAsync")
            Toggle(isOn: $request.useRequestObject) {
                Text("Use URLRequest object")
            }
            .accessibilityIdentifier("useRequestObject")
            Toggle(isOn: $request.useTaskDelegate) {
                Text("Use a task delegate")
            }
            .accessibilityIdentifier("useTaskDelegate")
            Toggle(isOn: $request.useSessionDelegate) {
                Text("Use a session delegate")
            }
            .accessibilityIdentifier("useSessionDelegate")
            Toggle(isOn: $request.useSharedSession) {
                Text("Use URLSession.shared")
            }
            .accessibilityIdentifier("useSharedSession")
            Toggle(isOn: $request.usePreConfigureSession) {
                Text("Use a session created before configure")
            }
            .accessibilityIdentifier("usePreConfigureSession")
            Toggle(isOn: $request.usePlainSessionDelegate) {
                Text("Use a URLSessionDelegate-only session delegate")
            }
            .accessibilityIdentifier("usePlainSessionDelegate")

            Button(action: {
                responseSummary = "..."
                taskDelegate.wasCalled = false
                sessionDelegate.wasCalled = false
                taskDelegateCalled = false
                sessionDelegateCalled = false
                // Add an attribute with the request-id, so we can find it in the collector's output.
                let baggage = OpenTelemetry.instance.baggageManager.baggageBuilder()
                    .put(
                        key: EntryKey(name: "request-id")!,
                        value: EntryValue(string: request.description)!,
                        metadata: nil
                    )
                    .build()
                Task {
                    responseSummary = await OpenTelemetry.instance.contextProvider
                        .withActiveBaggage(baggage) {
                            await doNetworkRequest(request)
                        }
                    taskDelegateCalled = taskDelegate.wasCalled
                    sessionDelegateCalled = sessionDelegate.wasCalled
                }
            }) {
                Text("Do a network request")
            }
            .buttonStyle(.bordered)

            HStack {
                Text("Request ID")
                Spacer()
                Text(request.description)
            }
            HStack {
                Text("Response Status Code")
                Spacer()
                Text(responseSummary)
                    .accessibilityIdentifier("responseStatusCode")
            }
            HStack {
                Text("Task Delegate Called")
                Spacer()
                Text(taskDelegateCalled ? "✅" : "❌")
                    .accessibilityIdentifier("taskDelegateCalled")
            }
            HStack {
                Text("Session Delegate Called")
                Spacer()
                Text(sessionDelegateCalled ? "✅" : "❌")
                    .accessibilityIdentifier("sessionDelegateCalled")
            }

            Button(action: { responseSummary = "" }) {
                Text("Clear")
            }
        }
    }
}

#Preview {
    NetworkView()
}
