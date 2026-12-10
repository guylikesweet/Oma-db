import XCTest
import OmaSalesShared

final class SharedRulesBridgeTests: XCTestCase {
    func testKotlinSharedFrameworkIsLinked() {
        XCTAssertEqual(SharedNativeRules.shared.versionLabel(), "shared-rules-v1")
    }

    func testNigerianPhoneNormalization() {
        XCTAssertEqual(SharedNativeRules.shared.normalizeNigerianPhone(raw: "+234 801 234 5678"), "08012345678")
    }
}