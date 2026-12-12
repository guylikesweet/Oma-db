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

final class DeliveryConsolidationRulesTests: XCTestCase {
    func testMultipleSalesMustBelongToTheSameNonzeroBatch() {
        XCTAssertTrue(OmaDeliveryConsolidationRules.sameBatch([42, 42]))
        XCTAssertFalse(OmaDeliveryConsolidationRules.sameBatch([42, 43]))
        XCTAssertFalse(OmaDeliveryConsolidationRules.sameBatch([nil, nil]))
        XCTAssertFalse(OmaDeliveryConsolidationRules.sameBatch([42, nil]))
    }

    func testNigerianPhoneNormalizationAllowsSameCustomerConsolidation() {
        XCTAssertTrue(OmaDeliveryConsolidationRules.sameCustomerAttribute(
            phones: ["0801 234 5678", "+234 801 234 5678"],
            names: ["Ada", "Different Name"],
            cities: ["Lagos", "Abuja"],
            states: ["Lagos", "FCT"]
        ))
    }

    func testCustomerNameCityOrStateCanMatchWhenPhoneDoesNot() {
        XCTAssertTrue(OmaDeliveryConsolidationRules.sameCustomerAttribute(
            phones: ["08011111111", "08022222222"],
            names: ["  Ada   Obi ", "ada obi"],
            cities: ["Lagos", "Abuja"],
            states: ["Lagos", "FCT"]
        ))
        XCTAssertTrue(OmaDeliveryConsolidationRules.sameCustomerAttribute(
            phones: ["08011111111", "08022222222"],
            names: ["Ada", "Grace"],
            cities: ["LAGOS", " lagos "],
            states: ["Lagos", "FCT"]
        ))
    }

    func testDifferentCustomersCannotBeConsolidatedWithoutAnyMatchingIdentityField() {
        XCTAssertFalse(OmaDeliveryConsolidationRules.sameCustomerAttribute(
            phones: ["08011111111", "08022222222"],
            names: ["Ada", "Grace"],
            cities: ["Lagos", "Abuja"],
            states: ["Lagos", "FCT"]
        ))
    }
}
