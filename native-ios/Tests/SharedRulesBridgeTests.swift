import XCTest
import OmaSalesShared
@testable import OmaSales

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


final class PushNotificationRoutingTests: XCTestCase {
    func testShipmentArrivalRoutesToTheCorrectBatch() {
        XCTAssertEqual(OmaNotificationRoute.parse(["type": "batch_arrival", "batch_id": "27"]), .shipping(27))
        XCTAssertEqual(OmaNotificationRoute.parse(["type": "shipment_arrival", "shipment_batch_id": 31]), .shipping(31))
    }

    func testChatAndMentionNotificationsRouteToTheMessage() {
        XCTAssertEqual(OmaNotificationRoute.parse(["type": "chat_message", "chat_message_id": "88"]), .chat(88))
        XCTAssertEqual(OmaNotificationRoute.parse(["type": "chat_reaction", "message_id": 91]), .chat(91))
        XCTAssertEqual(OmaNotificationRoute.parse(["type": "chat_message"]), .chat(nil))
    }

    func testDeliveryNotificationsRouteToDeliveryQueue() {
        XCTAssertEqual(OmaNotificationRoute.parse(["type": "delivery_status", "delivery_id": "14"]), .delivery)
    }

    func testUnknownNotificationsFallBackToDashboard() {
        XCTAssertEqual(OmaNotificationRoute.parse(["type": "unrecognised_event"]), .dashboard)
        XCTAssertEqual(OmaNotificationRoute.parse([:]), .dashboard)
    }
}
