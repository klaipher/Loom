import LoomSupport
import AppKit

enum LoomFrameRates {
    static var decorative: CAFrameRateRange { CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) }
    static var constrainedBackdrop: CAFrameRateRange { CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30) }
    private static let geometryKeys = ["position", "bounds", "transform", "path", "cornerRadius", "shadowPath"]

    static func movesGeometry(_ keyPath: String) -> Bool {
        geometryKeys.contains { keyPath == $0 || keyPath.hasPrefix($0 + ".") }
    }

    static func interactive(constrained: Bool) -> CAFrameRateRange {
        constrained ? decorative : CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    }

    static var thermallyConstrained: Bool {
        let state = ProcessInfo.processInfo.thermalState
        return state == .serious || state == .critical
    }

    static var constrained: Bool {
        thermallyConstrained || ProcessInfo.processInfo.loomLowPowerMode
    }
}

extension CAAnimation {
    func loomSetDecorativeRate() {
        preferredFrameRateRange = LoomFrameRates.decorative
    }

    func loomSetInteractiveRate() {
        preferredFrameRateRange = LoomFrameRates.interactive(constrained: LoomFrameRates.constrained)
    }
}
