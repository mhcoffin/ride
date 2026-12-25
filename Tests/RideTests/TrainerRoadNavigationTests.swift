import XCTest
import WebKit
@testable import Ride

final class TrainerRoadNavigationTests: XCTestCase {
    @MainActor
    func testBlocksWorkoutLauncherAndNativeDestinations() throws {
        for address in [
            "https://www.trainerroad.com/app/cycling/workouts/123/open?plannedActivityId=456&intensityPercent=95",
            "https://trainerroad.com/cycling/workouts/123/open",
            "http://WWW.TRAINERROAD.COM/app/cycling/workouts/123/OPEN/#fragment",
            "trainerroad://workoutPlayer/123?plannedActivityId=456",
            "TrainerRoad://join-group-workout/123",
            "trainerroad:calendar"
        ] {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertEqual(TrainerRoadWebController.navigationPolicy(for: url), .cancel, address)
        }
    }

    @MainActor
    func testAllowsSignInCalendarDetailsAndImport() throws {
        for address in [
            "https://www.trainerroad.com/app/login?ReturnUrl=%2Fapp%2Fcareer",
            "https://accounts.example.com/login?next=trainerroad://calendar",
            "https://www.trainerroad.com/app/career",
            "https://www.trainerroad.com/app/calendar/rider?currentWeek=2026-12-21",
            "https://www.trainerroad.com/app/cycling/workouts/123?plannedActivityId=456",
            "https://www.trainerroad.com/app/cycling/workouts/123-opener#open",
            "https://www.trainerroad.com/api/workoutdetails/123",
            "https://www.trainerroad.com.example.org/app/cycling/workouts/123/open",
            "about:blank",
            "ride://import?data=abc"
        ] {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertEqual(TrainerRoadWebController.navigationPolicy(for: url), .allow, address)
        }
    }

    @MainActor
    func testBlockedNavigationLeavesPageAvailableForCapture() async throws {
        _ = NSApplication.shared
        let fixture = CaptureFixture()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // Keep even a failed policy check local. Divert capture messages away from Application Support.
        config.setURLSchemeHandler(fixture, forURLScheme: "trainerroad")
        config.userContentController.add(fixture, name: "rideCapture")
        let view = WKWebView(frame: .zero, configuration: config)
        let controller = TrainerRoadWebController()
        view.navigationDelegate = controller
        view.uiDelegate = controller
        controller.webView = view

        let details = try XCTUnwrap(URL(string: "ride-test://site/app/cycling/workouts/123"))
        let automatic = expectation(description: "Automatic capture on workout details")
        fixture.capture = automatic
        view.loadHTMLString("""
            <a target="_blank" href="trainerroad://workoutPlayer/123">Open in App</a>
            <script>
            window.fetch = async url => {
                if (url !== '/api/workoutdetails/123') throw Error(url);
                return { ok: true, text: async () => '{"WorkoutData":[]}' };
            };
            </script>
            """, baseURL: details)
        await fulfillment(of: [automatic], timeout: 5)

        for script in [
            "document.querySelector('a').click()",
            "location.href = 'trainerroad://workoutPlayer/123'",
            "window.open('trainerroad://workoutPlayer/123', '_blank')",
            "window.open('https://www.trainerroad.com/app/cycling/workouts/123/open?plannedActivityId=456', '_blank')"
        ] {
            let blocked = expectation(description: script)
            let observer = controller.$showAppLaunchNotice.filter { $0 }.sink { _ in blocked.fulfill() }
            defer { observer.cancel() }
            _ = try await view.evaluateJavaScript(script)
            await fulfillment(of: [blocked], timeout: 5)
            XCTAssertEqual(view.url, details)
            controller.showAppLaunchNotice = false
        }

        let manual = expectation(description: "Capture Page still works")
        fixture.capture = manual
        controller.captureFromCurrentPage()
        await fulfillment(of: [manual], timeout: 5)
    }
}

@MainActor
private final class CaptureFixture: NSObject, WKScriptMessageHandler, WKURLSchemeHandler {
    var capture: XCTestExpectation?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        XCTAssertEqual(message.body as? String, #"{"WorkoutData":[]}"#)
        capture?.fulfill()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        XCTFail("Native TrainerRoad URL reached the scheme handler")
        urlSchemeTask.didFailWithError(URLError(.cancelled))
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
