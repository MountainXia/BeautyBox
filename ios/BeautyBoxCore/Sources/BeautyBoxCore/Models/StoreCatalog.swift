import Foundation

public struct StoreCatalog: Codable, Sendable {
    public let productIDs: [String]
    public let freeLimits: [String: Int]

    public init(productIDs: [String], freeLimits: [String: Int]) {
        self.productIDs = productIDs
        self.freeLimits = freeLimits
    }

    public func grantsPro(productID: String, isRevoked: Bool, isUpgraded: Bool) -> Bool {
        productIDs.contains(productID) && !isRevoked && !isUpgraded
    }

    public func limit(for feature: String, hasPro: Bool) -> Int? {
        hasPro ? nil : freeLimits[feature]
    }
}
