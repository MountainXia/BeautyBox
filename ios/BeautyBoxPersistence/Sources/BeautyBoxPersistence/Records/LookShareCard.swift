import Foundation

public enum ShareCardKind: String, CaseIterable, Hashable, Sendable {
    case look, wear, products

    public var title: String {
        switch self {
        case .look: "妆容展示"
        case .wear: "持妆实测"
        case .products: "产品清单"
        }
    }
}

public struct LookShareFields: OptionSet, Equatable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let name = Self(rawValue: 1 << 0)
    public static let date = Self(rawValue: 1 << 1)
    public static let styleAndScene = Self(rawValue: 1 << 2)
    public static let rating = Self(rawValue: 1 << 3)
    public static let products = Self(rawValue: 1 << 4)
    public static let photo = Self(rawValue: 1 << 5)
    public static let wearTime = Self(rawValue: 1 << 6)
}

public struct LookShareCard: Encodable, Sendable {
    public struct ProductName: Encodable, Sendable {
        public let brand: String?
        public let name: String
        public let shade: String?
    }

    public let title: String
    public let lookName: String?
    public let date: String?
    public let style: String?
    public let scene: String?
    public let rating: Int?
    public let wearTime: String?
    public let assetID: String?
    public let products: [ProductName]

    public init(entry: LookAggregate, kind: ShareCardKind, fields: LookShareFields, wear: WearReviewRecord? = nil) {
        title = kind.title
        lookName = fields.contains(.name) ? entry.look.name : nil
        date = fields.contains(.date) ? entry.look.lookDate : nil
        style = fields.contains(.styleAndScene) ? entry.look.style : nil
        scene = fields.contains(.styleAndScene) ? entry.look.scene : nil
        rating = fields.contains(.rating) ? (kind == .wear ? wear?.rating : entry.look.selfRating) : nil
        if kind == .wear, fields.contains(.wearTime), let wear {
            wearTime = wear.timepoint == .custom ? "\(wear.minutes) 分钟" : wear.timepoint.title
        } else {
            wearTime = nil
        }
        assetID = fields.contains(.photo) ? (kind == .wear ? wear?.assetID : entry.look.coverAssetId) : nil
        products = fields.contains(.products) ? entry.linkedItems.map {
            ProductName(brand: $0.brandNameSnapshot, name: $0.productNameSnapshot, shade: $0.shadeSnapshot)
        } : []
    }
}
