import SwiftUI

struct ClickActivationControls: View {
    @ObservedObject var activation: ClickActivation
    let canStart: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 18) {
                Button("Activate Zwift Clicks") { activation.start() }
                    .disabled(!canStart)
                Toggle("Automatically at startup when due (20 hours)", isOn: $activation.automatic)
            }
            if canStart {
                Text("Pair your Clicks in Zwift first and enable Background Pairing. Ride pauses Bluetooth, opens Zwift, waits for the Left Click connection and authentication handshake in Zwift’s log, then reconnects.")
            } else {
                Text("Finish your ride or resolve ride recovery before activating.")
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shared by the main window (startup) and the settings sheet (manual).
struct ClickActivationOverlay: ViewModifier {
    let controller: ZwiftClickController
    @ObservedObject var activation: ClickActivation

    func body(content: Content) -> some View {
        content
            .disabled(activation.isPresented)
            .interactiveDismissDisabled(activation.isPresented)
            .overlay {
                if activation.isPresented {
                    ZStack {
                        Color.black.opacity(0.4)
                        panel
                    }
                }
            }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Activate Zwift Clicks", systemImage: "gamecontroller.fill")
                .font(.headline)
            if let result = activation.result {
                Text(result)
                if activation.showInputCheck {
                    ClickInputCheck(controller: controller)
                }
                Button("OK") { activation.dismissResult() }
                    .keyboardShortcut(.defaultAction)
            } else {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(activation.message)
                }
                if activation.closing {
                    Text("Ride will resume Bluetooth within 20 seconds.").font(.caption)
                } else {
                    Text("Ride pauses Bluetooth for up to four minutes. If you’ve paired and quit Zwift and Ride is still waiting, choose Finish Manually.")
                        .font(.caption)
                    HStack {
                        Button("Cancel") { activation.cancel() }
                        Spacer()
                        Button("Finish Manually") { activation.finishManually() }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 390, alignment: .leading)
        .padding(22)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct ClickInputCheck: View {
    @ObservedObject var controller: ZwiftClickController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if controller.lastPress.count == ClickPod.allCases.count {
                Label("Both Clicks responded in Ride", systemImage: "checkmark.circle.fill")
                    .font(.headline)
            } else {
                Text("Press a button on each Click to test it in Ride.")
            }
            ForEach(ClickPod.allCases, id: \.self) { pod in
                ClickInputLabel(pod: pod, press: controller.lastPress[pod])
            }
        }
    }
}
