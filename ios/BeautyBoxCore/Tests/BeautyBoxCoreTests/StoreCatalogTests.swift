import Foundation
import Testing
@testable import BeautyBoxCore

@Test func subscriptionCatalogKeepsOffersAndLimitsConfigurable() throws {
    let empty = try JSONDecoder().decode(StoreCatalog.self,
        from: Data(#"{"productIDs":[],"freeLimits":{}}"#.utf8))
    #expect(!empty.grantsPro(productID: "test.external", isRevoked: false, isUpgraded: false))
    #expect(empty.limit(for: "test-feature", hasPro: false) == nil)

    let configured = StoreCatalog(productIDs: ["test.month", "test.year", "test.once"],
                                  freeLimits: ["test-feature": 3])
    #expect(configured.grantsPro(productID: "test.month", isRevoked: false, isUpgraded: false))
    #expect(configured.grantsPro(productID: "test.once", isRevoked: false, isUpgraded: false))
    #expect(!configured.grantsPro(productID: "test.month", isRevoked: true, isUpgraded: false))
    #expect(!configured.grantsPro(productID: "test.month", isRevoked: false, isUpgraded: true))
    #expect(!configured.grantsPro(productID: "test.external", isRevoked: false, isUpgraded: false))
    #expect(configured.limit(for: "test-feature", hasPro: false) == 3)
    #expect(configured.limit(for: "test-feature", hasPro: true) == nil)
}
