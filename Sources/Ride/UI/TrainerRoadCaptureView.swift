import SwiftUI
import WebKit
import AppKit

public struct TrainerRoadCaptureView: View {
    @ObservedObject var engine: RideEngine
    var onLoaded: () -> Void

    @StateObject private var controller = TrainerRoadWebController()
    @State private var copiedBookmarklet = false

    public init(engine: RideEngine, onLoaded: @escaping () -> Void) {
        self.engine = engine
        self.onLoaded = onLoaded
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Browser navigation & capture bar
            HStack(spacing: 8) {
                Button { controller.goBack() } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!controller.canGoBack)

                Button { controller.reload() } label: {
                    Image(systemName: "arrow.clockwise")
                }

                Button("Calendar") {
                    controller.load(urlString: "https://www.trainerroad.com/app/career")
                }
                .controlSize(.small)

                Text(controller.currentURLString)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    controller.captureFromCurrentPage()
                } label: {
                    Label("Capture Page", systemImage: "arrow.down.doc")
                }
                .controlSize(.small)
                .help("Fetch the workout intervals for the currently open TrainerRoad workout URL")

                Button {
                    copyBookmarklet()
                } label: {
                    Label(copiedBookmarklet ? "Copied!" : "Bookmarklet", systemImage: copiedBookmarklet ? "checkmark" : "bookmark")
                }
                .controlSize(.small)
                .help("Copy a 1-click bookmarklet for Chrome/Safari that opens any TrainerRoad workout directly in Ride")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.35))

            // Captured Workout Ready Banner
            if let captured = controller.capturedWorkout {
                let minPct = Int((captured.intervals.map { min($0.startPowerFraction, $0.endPowerFraction) }.min() ?? 0.5) * 100)
                let maxPct = Int((captured.intervals.map { max($0.startPowerFraction, $0.endPowerFraction) }.max() ?? 1.0) * 100)
                let ftpBadge = controller.capturedFTP.map { " · FTP \(Int($0)) W" } ?? ""
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.green)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Captured: \(captured.name)")
                            .font(.subheadline.bold())
                        Text("\(formatTime(captured.totalDuration)) · \(captured.intervals.count) intervals · \(minPct)%–\(maxPct)% FTP\(ftpBadge)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("Load into Ride") {
                        if let trFTP = controller.capturedFTP {
                            engine.ftp = trFTP
                        }
                        engine.addAndSelectWorkout(captured, persist: true)
                        onLoaded()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.green.opacity(0.14))
                .overlay(alignment: .bottom) { Divider() }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text(controller.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.background)
                .overlay(alignment: .bottom) { Divider() }
            }

            // Embedded WKWebView (persists TrainerRoad cookies natively)
            TrainerRoadWebView(controller: controller)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .alert("TrainerRoad app launch blocked", isPresented: $controller.showAppLaunchNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Choose “View Details” on the workout to capture it in Ride.")
        }
    }

    private func copyBookmarklet() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.bookmarkletSource, forType: .string)
        copiedBookmarklet = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            copiedBookmarklet = false
        }
    }

    /// 1-click Chrome/Safari bookmarklet: fetches `/api/workoutdetails/<id>` using
    /// the user's logged-in TR session, extracts intervals from `WorkoutData`, and opens `ride://import?data=...`.
    public static let bookmarkletSource: String = {
        let js = """
        (async()=>{try{const m=location.href.match(/workouts\\/(\\d+)/i)||location.href.match(/\\/(\\d+)[^/]*$/);if(!m){alert('Open a TrainerRoad workout page first.');return;}let r=await fetch('/api/workoutdetails/'+m[1],{credentials:'include'});if(!r.ok)r=await fetch('/app/api/workoutdetails/'+m[1],{credentials:'include'});if(!r.ok)throw new Error('HTTP '+r.status);const d=await r.json();const w=d.Workout||d.workout||d;const det=w.Details||w.details||{};const wd=w.WorkoutData||w.workoutData||[];if(wd.length<2)throw new Error('No WorkoutData points found.');const getT=p=>(p.Tick??p.Seconds??0);const scale=((getT(wd[1])-getT(wd[0]))>=500)?0.001:1;const pts=wd.map((p,i)=>({t:getT(p)*scale,p:p.FtpPercent,s:i<wd.length-1?(wd[i+1].FtpPercent-p.FtpPercent)/Math.max(1e-6,(getT(wd[i+1])-getT(p))*scale):0}));const sc=i=>i>0&&i<pts.length-1&&Math.abs(pts[i].s-pts[i-1].s)>=1e-3;const ivs=[];for(let i=1,st=0;i<pts.length;i++){if(i===pts.length-1||(sc(i)&&!sc(i+1))){const dur=Math.round(pts[i].t-pts[st].t);if(dur>=1){const sp=pts[st].p;const ep=Math.round(sp+dur*pts[st].s);ivs.push({duration:dur,startPower:sp,endPower:ep});}st=i;}}const payload=JSON.stringify({name:det.WorkoutName||'TrainerRoad Workout',ftp:det.MemberFtp||undefined,intervals:ivs});const b64=btoa(unescape(encodeURIComponent(payload))).replace(/\\+/g,'-').replace(/\\//g,'_').replace(/=+$/,'');location.href='ride://import?data='+b64;}catch(e){alert('Ride capture error: '+e.message);}})();
        """
        return "javascript:" + js
    }()
}

@MainActor
final class TrainerRoadWebController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    @Published var currentURLString: String = "https://www.trainerroad.com/app/career"
    @Published var canGoBack: Bool = false
    @Published var showAppLaunchNotice = false
    @Published var capturedWorkout: Workout?
    @Published var capturedFTP: Double?
    @Published var statusMessage: String = "Sign into TrainerRoad and click any scheduled workout — Ride automatically captures its exact power intervals."

    weak var webView: WKWebView?

    func load(urlString: String) {
        guard let url = URL(string: urlString) else { return }
        webView?.load(URLRequest(url: url))
    }

    func goBack() {
        webView?.goBack()
    }

    func reload() {
        webView?.reload()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // Include redirects, subframes and links targeting a new window.
        let policy = Self.navigationPolicy(for: navigationAction.request.url)
        if policy == .cancel { showAppLaunchNotice = true }
        decisionHandler(policy)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // window.open can bypass the navigation delegate. Keep Ride's existing no-popup behavior.
        if Self.navigationPolicy(for: navigationAction.request.url) == .cancel {
            showAppLaunchNotice = true
        }
        return nil
    }

    static func navigationPolicy(for url: URL?) -> WKNavigationActionPolicy {
        guard let url, let scheme = url.scheme?.lowercased() else { return .allow }
        // The launcher assigns trainerroad://workoutPlayer/… to location.href. On macOS
        // WebKit's default policy can send unhandled schemes to NSWorkspace.
        if scheme == "trainerroad" { return .cancel }

        // Stop the web launcher itself so the workout and its View Details button stay in place.
        guard scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(), host == "www.trainerroad.com" || host == "trainerroad.com"
        else { return .allow }
        let launcher = #"^/(?:app/)?cycling/workouts/[^/]+/open/*$"#
        return url.path.range(of: launcher, options: [.regularExpression, .caseInsensitive]) == nil ? .allow : .cancel
    }

    func captureFromCurrentPage() {
        statusMessage = "Fetching full workout intervals from TrainerRoad…"
        let js = """
        (async () => {
            const m = location.href.match(/workouts\\/(\\d+)/i) || location.href.match(/workoutId=(\\d+)/i) || location.href.match(/\\/(\\d+)(?:-[^/?#]+)?(?:[?#].*)?$/);
            if (!m) {
                window.webkit.messageHandlers.rideCapture.postMessage(JSON.stringify({ __rideError: 'Open a specific TrainerRoad workout page first (click a workout on your calendar).' }));
                return;
            }
            const id = m[1];
            const endpoints = ['/api/workoutdetails/' + id, '/app/api/workoutdetails/' + id];
            for (const ep of endpoints) {
                try {
                    const res = await fetch(ep, { credentials: 'include' });
                    if (!res.ok) continue;
                    const text = await res.text();
                    if (text.includes('WorkoutData') || text.includes('IntervalData')) {
                        window.webkit.messageHandlers.rideCapture.postMessage(text);
                        return;
                    }
                } catch (_) {}
            }
            window.webkit.messageHandlers.rideCapture.postMessage(JSON.stringify({ __rideError: 'Could not load workoutdetails for ID ' + id + '. Make sure you are signed in and viewing a workout page.' }));
        })();
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        currentURLString = webView.url?.absoluteString ?? currentURLString
        canGoBack = webView.canGoBack
        if currentURLString.range(of: #"/workouts/\d+"#, options: .regularExpression) != nil {
            captureFromCurrentPage()
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        currentURLString = webView.url?.absoluteString ?? currentURLString
        canGoBack = webView.canGoBack
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "rideCapture", let jsonString = message.body as? String else { return }
        let data = Data(jsonString.utf8)

        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["__rideError"] as? String {
            statusMessage = err
            return
        }

        // Save last raw capture for troubleshooting if needed
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let dir = appSupport.appendingPathComponent("Ride", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: dir.appendingPathComponent("last_tr_capture.json"), options: .atomic)
        }

        if let result = try? WorkoutShorthandParser.parseTrainerRoadCapture(data) {
            capturedWorkout = result.workout
            capturedFTP = result.memberFTP
            let minPct = Int((result.workout.intervals.map { min($0.startPowerFraction, $0.endPowerFraction) }.min() ?? 0.5) * 100)
            let maxPct = Int((result.workout.intervals.map { max($0.startPowerFraction, $0.endPowerFraction) }.max() ?? 1.0) * 100)
            let ftpNote = result.memberFTP.map { ", FTP \(Int($0))W" } ?? ""
            statusMessage = "Captured \(result.workout.name) (\(result.workout.intervals.count) intervals, \(minPct)%–\(maxPct)% FTP\(ftpNote))"
        }
    }

    /// Passively intercepts TrainerRoad's workoutdetails JSON responses in WKWebView,
    /// and auto-fetches full `/api/workoutdetails/<id>` if the SPA only loaded partial metadata.
    static let passiveCaptureScript: String = """
    (() => {
        if (window.__rideHooked) return;
        window.__rideHooked = true;
        let lastFetchedId = null;
        const fetchFullById = async (id) => {
            if (!id || id === lastFetchedId) return;
            lastFetchedId = id;
            for (const ep of ['/api/workoutdetails/' + id, '/app/api/workoutdetails/' + id]) {
                try {
                    const r = await fetch(ep, { credentials: 'include' });
                    if (!r.ok) continue;
                    const t = await r.text();
                    if (t.includes('WorkoutData') || t.includes('workoutData')) {
                        window.webkit.messageHandlers.rideCapture.postMessage(t);
                        return;
                    }
                } catch (_) {}
            }
        };
        const sendIfWorkout = (url, text) => {
            if (!text || text.length < 40) return;
            const hasFullData = text.includes('WorkoutData') || text.includes('workoutData');
            if (hasFullData) {
                try {
                    window.webkit.messageHandlers.rideCapture.postMessage(text);
                } catch (_) {}
                return;
            }
            if (text.includes('IntervalData') || text.includes('intervalData') || (url && url.toLowerCase().includes('workoutdetails'))) {
                // Forward raw payload for inspection AND try upgrading via /api/workoutdetails/<id>
                try {
                    const m = (url || '').match(/(\\d{3,})/) || location.href.match(/workouts\\/(\\d+)/i);
                    let id = m ? m[1] : null;
                    if (!id) {
                        const obj = JSON.parse(text);
                        const w = obj.Workout || obj.workout || obj;
                        const det = w.Details || w.details || w;
                        id = det.Id || det.id || det.WorkoutId || det.workoutId || null;
                    }
                    if (id) {
                        fetchFullById(String(id));
                    }
                } catch (_) {}
                try {
                    window.webkit.messageHandlers.rideCapture.postMessage(text);
                } catch (_) {}
            }
        };
        const origFetch = window.fetch;
        window.fetch = async function(...args) {
            const resp = await origFetch.apply(this, args);
            try {
                const url = typeof args[0] === 'string' ? args[0] : (args[0] && args[0].url) || '';
                if (url.toLowerCase().includes('workout')) {
                    resp.clone().text().then(t => sendIfWorkout(url, t)).catch(() => {});
                }
            } catch (_) {}
            return resp;
        };
        const origOpen = XMLHttpRequest.prototype.open;
        const origSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function(method, url) {
            this.__rideURL = url;
            return origOpen.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function() {
            this.addEventListener('load', function() {
                try {
                    if (typeof this.responseText === 'string') {
                        sendIfWorkout(this.__rideURL || '', this.responseText);
                    }
                } catch (_) {}
            });
            return origSend.apply(this, arguments);
        };
    })();
    """
}

private struct TrainerRoadWebView: NSViewRepresentable {
    @ObservedObject var controller: TrainerRoadWebController

    func makeNSView(context: Context) -> WKWebView {
        let contentController = WKUserContentController()
        let script = WKUserScript(
            source: TrainerRoadWebController.passiveCaptureScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        contentController.addUserScript(script)
        contentController.add(controller, name: "rideCapture")

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = controller
        webView.uiDelegate = controller
        webView.allowsBackForwardNavigationGestures = true
        controller.webView = webView
        webView.load(URLRequest(url: URL(string: "https://www.trainerroad.com/app/career")!))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
