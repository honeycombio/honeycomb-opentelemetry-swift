import XCTest

private let uiUpdateTimeout = 0.200
private let networkRequestTimeout = 5.0

extension XCUIApplication {

    /// Helper to get the state of a SwiftUI Toggle control.
    func getToggle(_ name: String) -> Bool {
        let toggle = self.switches[name]
        XCTAssertTrue(toggle.waitForExistence(timeout: uiUpdateTimeout), "missing toggle: \(name)")

        return toggle.value as? String == "1"
    }

    /// Helper to set the state of a SwiftUI Toggle control.
    func setToggle(_ name: String, to value: Bool) {
        if getToggle(name) == value {
            return
        }

        let toggle = self.switches[name]
        XCTAssertTrue(toggle.exists, "missing toggle: \(name)")
        toggle.switches.firstMatch.tap()
    }
}

final class SmokeTestUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
    }

    func testSimpleSpan() throws {
        let app = XCUIApplication()
        app.launch()

        app.buttons["Send simple span"].tap()
        app.buttons["Flush"].tap()
    }

    func testMetricKit() throws {
        let app = XCUIApplication()
        app.launch()

        app.buttons["Send fake MetricKit data"].tap()
        app.buttons["Flush"].tap()
    }

    func testErrorLogging() throws {
        let app = XCUIApplication()
        app.launch()

        app.buttons["Send fake error data"].tap()
        app.buttons["Flush"].tap()
    }

    /// Sends the requests that smoke-e2e.bats uses to check the URLSession request filter, span
    /// name provider, and error status.
    ///
    /// The responses are the same with or without the callbacks, so this only checks that all three
    /// requests complete. The spans are checked from the collector's output.
    func testNetworkFilterNameAndErrorStatus() throws {
        let app = XCUIApplication()
        app.launch()

        app.buttons["Send filter, name, and error requests"].tap()

        // In order: the filtered request, the renamed one, and the one that answers with a 500.
        let summary = app.staticTexts
            .matching(
                NSPredicate(
                    format: "identifier=%@ && label=%@",
                    "filterNameErrorSummary",
                    "200 200 500"
                )
            )
            .firstMatch
        XCTAssert(summary.waitForExistence(timeout: networkRequestTimeout))

        app.buttons["Flush"].tap()
    }

    func testNetworking() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Network"].tap()
        XCTAssert(app.staticTexts["Network Playground"].waitForExistence(timeout: uiUpdateTimeout))

        // Test all combinations of networking options.
        for (requestType, typeStr) in [
            ("Data", "data"), ("Download", "download"), ("Upload", "upload"),
        ] {
            for (useAsync, asyncStr) in [(true, "async"), (false, "callback")] {
                for (useRequestObject, requestStr) in [(true, "obj"), (false, "url")] {
                    for (useTaskDelegate, taskStr) in [(true, "-task"), (false, "")] {
                        // URLSession.shared can't have a session delegate, the session created before
                        // configure has none, and the plain session delegate replaces the
                        // URLSessionTaskDelegate one, so none of them is combined with it.
                        for (
                            useSessionDelegate, useSharedSession, usePreConfigure, usePlain,
                            sessionStr
                        ) in [
                            (true, false, false, false, "-session"),
                            (false, false, false, false, ""),
                            (false, true, false, false, "-shared"),
                            (false, false, true, false, "-preconfigure"),
                            (false, false, false, true, "-plainsession"),
                        ] {
                            if useAsync && useTaskDelegate {
                                // The await/async API doesn't allow passing in a delegate.
                                continue
                            }
                            if requestType == "Upload" && !useRequestObject {
                                // Using only a URL with an upload request doesn't really make sense.
                                continue
                            }

                            // Configure the request.
                            app.segmentedControls.buttons[requestType].tap()
                            app.setToggle("useAsync", to: useAsync)
                            app.setToggle("useRequestObject", to: useRequestObject)
                            app.setToggle("useTaskDelegate", to: useTaskDelegate)
                            app.setToggle("useSessionDelegate", to: useSessionDelegate)
                            app.setToggle("useSharedSession", to: useSharedSession)
                            app.setToggle("usePreConfigureSession", to: usePreConfigure)
                            app.setToggle("usePlainSessionDelegate", to: usePlain)

                            // Make sure that the request is configured correctly.
                            let requestID =
                                "\(typeStr)-\(asyncStr)-\(requestStr)\(taskStr)\(sessionStr)"
                            XCTAssert(
                                app.staticTexts[requestID]
                                    .waitForExistence(timeout: uiUpdateTimeout),
                                requestID
                            )

                            // Clear the status fields.
                            app.buttons["Clear"].tap()
                            let clearStatus = app.staticTexts
                                .matching(
                                    NSPredicate(
                                        format: "identifier=%@ && label=%@",
                                        "responseStatusCode",
                                        ""
                                    )
                                )
                                .firstMatch
                            XCTAssert(
                                clearStatus.waitForExistence(timeout: uiUpdateTimeout),
                                requestID
                            )

                            // Do the request.
                            app.buttons["Do a network request"].tap()

                            // Wait for the request to finish.
                            let status = app.staticTexts
                                .matching(
                                    NSPredicate(
                                        format: "identifier=%@ && label=%@",
                                        "responseStatusCode",
                                        "200"
                                    )
                                )
                                .firstMatch
                            XCTAssert(
                                status.waitForExistence(timeout: networkRequestTimeout),
                                requestID
                            )

                            // Verify that the callbacks we called correctly.
                            let expectTaskDelegateCalled = useTaskDelegate ? "✅" : "❌"
                            let actualTaskDelegateCalled = app.staticTexts["taskDelegateCalled"]
                                .label
                            XCTAssertEqual(
                                expectTaskDelegateCalled,
                                actualTaskDelegateCalled,
                                requestID
                            )

                            let expectSessionDelegateCalled =
                                (useSessionDelegate && !useTaskDelegate) ? "✅" : "❌"
                            let actualSessionDelegateCalled =
                                app.staticTexts["sessionDelegateCalled"].label
                            XCTAssertEqual(
                                expectSessionDelegateCalled,
                                actualSessionDelegateCalled,
                                requestID
                            )

                        }
                    }
                }
            }
        }

        app.buttons["Core"].tap()
        XCTAssert(app.buttons["Flush"].waitForExistence(timeout: uiUpdateTimeout))
        app.buttons["Flush"].tap()
    }

    func testUIKitNavigationInstrumentation() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["UIKit"].tap()
        XCTAssert(app.buttons["Go To UIKit App"].waitForExistence(timeout: uiUpdateTimeout))

        app.buttons["Core"].tap()
        XCTAssert(app.buttons["Flush"].waitForExistence(timeout: uiUpdateTimeout))
        app.buttons["Flush"].tap()
    }

    func testUIKitInteractionInstrumentation() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["UIKit"].tap()
        XCTAssert(app.buttons["Go To UIKit App"].waitForExistence(timeout: uiUpdateTimeout))
        app.buttons["Go To UIKit App"].tap()

        XCTAssert(app.staticTexts["Sample UIKit App"].waitForExistence(timeout: uiUpdateTimeout))

        app.buttons["Simple Button"].tap()
        app.buttons["Accessible Button"].tap()
        app.switches.firstMatch.tap()
        app.buttons["Segmented"].tap()

        app.buttons["Core"].tap()
        XCTAssert(app.buttons["Flush"].waitForExistence(timeout: uiUpdateTimeout))
        app.buttons["Flush"].tap()
    }

    func testRenderPerformace() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["View Instrumentation"].tap()
        XCTAssert(app.staticTexts["enable slow render"].waitForExistence(timeout: uiUpdateTimeout))

        app.setToggle("enable slow render", to: true)

        // make sure the metrics get flushed
        app.buttons["Core"].tap()
        XCTAssert(app.buttons["Flush"].waitForExistence(timeout: uiUpdateTimeout))
        app.buttons["Flush"].tap()
    }

    func testLaunchPerformance() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            // This measures how long it takes to launch your application.
            measure(metrics: [XCTApplicationLaunchMetric()]) {
                XCUIApplication().launch()
            }
        }
    }

    func testNavigations() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Navigation"].tap()
        XCTAssert(app.buttons["Yosemite"].waitForExistence(timeout: uiUpdateTimeout))

        app.setToggle("Include path prefix", to: true)
        app.buttons["Yosemite"].tap()

        app.setToggle("Use Split View", to: true)

        XCTAssert(app.staticTexts["Yosemite"].waitForExistence(timeout: uiUpdateTimeout))
        app.staticTexts["Yosemite"].tap()

        XCTAssert(app.staticTexts["Oak Tree"].waitForExistence(timeout: uiUpdateTimeout))
        app.staticTexts["Oak Tree"].tap()

        XCTAssert(app.buttons["Back"].waitForExistence(timeout: uiUpdateTimeout))
        app.buttons["Back"].tap()

        // make sure the metrics get flushed
        app.buttons["Core"].tap()

        XCTAssert(app.buttons["Flush"].waitForExistence(timeout: uiUpdateTimeout))
        app.buttons["Flush"].tap()
    }
}
