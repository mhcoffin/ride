import Foundation

/// Tracks acquisition within one Bluetooth connection. Use the span of actual trainer
/// packets so a single sample followed by silence can't trigger an acquisition warning.
struct TrainerControlMonitor {
    private var firstPowerDate: Date?
    private var hasHeldControl = false

    mutating func observePower(at date: Date) {
        if firstPowerDate == nil {
            firstPowerDate = date
        }
    }

    mutating func observeStatus(_ status: BluetoothSensorStatus) {
        if status.hasTrainerControl {
            hasHeldControl = true
        }
    }

    func shouldWarn(
        mode: TrainerMode,
        connection: TrainerConnectionState,
        status: BluetoothSensorStatus,
        rideInProgress: Bool,
        isStale: Bool,
        lastPowerDate: Date?
    ) -> Bool {
        guard mode == .bluetooth, case .connected = connection,
              status.connectedTrainerID != nil, !status.hasTrainerControl,
              rideInProgress, !isStale, let firstPowerDate, let lastPowerDate else { return false }

        // Allow an initial request and a two-second FTMS retry. Revocation needs no grace.
        return hasHeldControl || lastPowerDate.timeIntervalSince(firstPowerDate) >= 3
    }
}
