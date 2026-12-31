import Foundation

/// Global accessibility coordinates. The origin is at the upper left of the main display.
public enum MagicPlacement: String, CaseIterable, Codable, Sendable {
    case fill, topRight, right, bottomRight, restore, bottomLeft, left, topLeft
    case center, wideLeft, narrowRight, narrowLeft, wideRight, top, bottom, pair

    public var title: String {
        switch self {
        case .fill: "最大化"
        case .topRight: "右上角"
        case .right: "右半屏"
        case .bottomRight: "右下角"
        case .restore: "还原"
        case .bottomLeft: "左下角"
        case .left: "左半屏"
        case .topLeft: "左上角"
        case .center: "居中"
        case .wideLeft: "左 ⅔"
        case .narrowRight: "右 ⅓"
        case .narrowLeft: "左 ⅓"
        case .wideRight: "右 ⅔"
        case .top: "上半屏"
        case .bottom: "下半屏"
        case .pair: "双窗 2∶1"
        }
    }

    public func frame(in screen: CGRect, original: CGRect, gap: Int) -> CGRect? {
        guard !screen.isNull, !screen.isInfinite, screen.width >= 200, screen.height >= 150,
            !original.isInfinite, !original.isNull, !original.isEmpty, (0...24).contains(gap)
        else { return nil }
        let g = CGFloat(gap)
        let rect = screen.insetBy(dx: g, dy: g)
        let w = (rect.width - g) / 2
        let h = (rect.height - g) / 2
        let short = ((rect.width - g) / 3).rounded(.down)
        let long = rect.width - g - short
        let halfWidth = w.rounded(.down)
        let halfHeight = h.rounded(.down)
        let otherWidth = rect.width - g - halfWidth
        let otherHeight = rect.height - g - halfHeight
        let x = rect.minX
        let y = rect.minY
        let x2 = x + halfWidth + g
        let y2 = y + halfHeight + g
        switch self {
        case .fill: return rect
        case .topLeft: return CGRect(x: x, y: y, width: halfWidth, height: halfHeight)
        case .topRight: return CGRect(x: x2, y: y, width: otherWidth, height: halfHeight)
        case .bottomLeft: return CGRect(x: x, y: y2, width: halfWidth, height: otherHeight)
        case .bottomRight: return CGRect(x: x2, y: y2, width: otherWidth, height: otherHeight)
        case .left: return CGRect(x: x, y: y, width: halfWidth, height: rect.height)
        case .right: return CGRect(x: x2, y: y, width: otherWidth, height: rect.height)
        case .top: return CGRect(x: x, y: y, width: rect.width, height: halfHeight)
        case .bottom: return CGRect(x: x, y: y2, width: rect.width, height: otherHeight)
        case .narrowLeft: return CGRect(x: x, y: y, width: short, height: rect.height)
        case .wideRight: return CGRect(x: rect.maxX - long, y: y, width: long, height: rect.height)
        case .wideLeft, .pair: return CGRect(x: x, y: y, width: long, height: rect.height)
        case .narrowRight: return CGRect(x: rect.maxX - short, y: y, width: short, height: rect.height)
        case .center:
            let size = CGSize(width: min(rect.width, original.width), height: min(rect.height, original.height))
            return CGRect(
                x: (rect.midX - size.width / 2).rounded(), y: (rect.midY - size.height / 2).rounded(),
                width: size.width, height: size.height)
        case .restore: return nil
        }
    }
}

public struct MagicLayout: Codable, Sendable, Equatable {
    public var slots: [MagicPlacement] = [
        .fill, .topRight, .right, .bottomRight, .restore, .bottomLeft, .left, .topLeft,
    ]
    public var gap = 0
    public var preferMagic = false
    public var partner = ""
    public var partnerLabel = ""
    public init() {}
    public var valid: Bool {
        slots.count == 8 && (0...24).contains(gap) && partner.utf8.count <= 512 && partnerLabel.utf8.count <= 512
    }
}
