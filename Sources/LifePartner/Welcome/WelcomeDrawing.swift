import AppKit

@MainActor final class WelcomeButton: ActionButton {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        renderBitmapLayer(self) { paint?(bounds, isEnabled && (hovered || isHighlighted)) }
    }
}
