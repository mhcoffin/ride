import SwiftUI

struct TrainerControlWarning: View {
    let openTrainerSettings: () -> Void

    var body: some View {
        Button(action: openTrainerSettings) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                Text("Ride can’t control trainer resistance")
                    .foregroundStyle(.white)
                Text("Check Trainer & Sensors")
                    .foregroundStyle(.yellow)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.yellow)
            }
            .font(.system(size: 16, weight: .bold, design: .rounded))
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(.black.opacity(0.9), in: Capsule())
            .overlay(Capsule().strokeBorder(.yellow, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .help("Open Trainer & Sensors to check the connection or reconnect your trainer.")
    }
}
