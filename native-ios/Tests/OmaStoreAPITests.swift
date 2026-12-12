import XCTest
import Foundation
@testable import OmaSales

private final class OmaMockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data))?
    static var capturedRequests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = self.request
        Self.capturedRequests.append(request)
        let (status, data) = Self.handler?(request) ?? (200, Data("{}".utf8))
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class OmaStoreAPITests: XCTestCase {
    private var session: URLSession!

    override func setUp() {
        super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OmaMockURLProtocol.self]
        session = URLSession(configuration: configuration)
        OmaMockURLProtocol.capturedRequests = []
        OmaMockURLProtocol.handler = nil
        SecureStore.remove("session")
    }

    override func tearDown() {
        SecureStore.remove("session")
        session.invalidateAndCancel()
        OmaMockURLProtocol.handler = nil
        OmaMockURLProtocol.capturedRequests = []
        super.tearDown()
    }

    func testPaymentLedgerUsesAuthenticatedSaleScopedEndpoint() async throws {
        try SecureStore.save(Data("ios-payment-contract-token".utf8), account: "session")
        OmaMockURLProtocol.handler = { _ in
            (200, Data("""
            {"sale_id":42,"total":18000,"amount_paid":6000,"outstanding":12000,"minimum_first_payment":7000,"payments":[]}
            """.utf8))
        }
        let store = OmaStore(
            baseURL: URL(string: "https://staging.example/api")!,
            urlSession: session
        )

        let ledger = try await store.paymentLedger(saleID: 42)
        let request = try XCTUnwrap(OmaMockURLProtocol.capturedRequests.first)

        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.path, "/api/v1/sales/42/payments")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ios-payment-contract-token")
        XCTAssertEqual(ledger["outstanding"] as? Int, 12000)
        XCTAssertEqual(ledger["minimum_first_payment"] as? Int, 7000)
    }

    func testPushRegistrationUsesAuthenticatedIOSPlatformContract() async throws {
        try SecureStore.save(Data("ios-push-contract-token".utf8), account: "session")
        OmaMockURLProtocol.handler = { _ in (200, Data("{\"registered\":true}".utf8)) }
        let store = OmaStore(
            baseURL: URL(string: "https://staging.example/api")!,
            urlSession: session
        )

        await store.registerPushToken("ios-fcm-device-token")
        let request = try XCTUnwrap(OmaMockURLProtocol.capturedRequests.first)
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/v1/notifications/register-device")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ios-push-contract-token")
        XCTAssertEqual(json["token"] as? String, "ios-fcm-device-token")
        XCTAssertEqual(json["platform"] as? String, "ios")
        XCTAssertEqual(json["notification_channel_version"] as? String, "native-ios-1")
    }
}


    func testPaymentRecordingSendsVerificationAndDuplicateProtectionFields() async throws {
        try SecureStore.save(Data("ios-payment-write-token".utf8), account: "session")
        OmaMockURLProtocol.handler = { _ in (200, Data("{}".utf8)) }
        let store = OmaStore(baseURL: URL(string: "https://staging.example/api")!, urlSession: session)

        try await store.recordPayment(saleID: 52, amount: "7000", reference: "BANK-REF-52", sessionID: "SESSION-52")
        let request = try XCTUnwrap(OmaMockURLProtocol.capturedRequests.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/v1/sales/52/payments")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ios-payment-write-token")
        XCTAssertEqual(json["amount"] as? String, "7000")
        XCTAssertEqual(json["transaction_reference"] as? String, "BANK-REF-52")
        XCTAssertEqual(json["session_id"] as? String, "SESSION-52")
        XCTAssertEqual(json["verification_confirmed"] as? Bool, true)
    }

    func testShippingBatchCapturesDiscountsPerEligibleSaleItem() async throws {
        try SecureStore.save(Data("ios-shipping-write-token".utf8), account: "session")
        OmaMockURLProtocol.handler = { _ in (200, Data("{}".utf8)) }
        let store = OmaStore(baseURL: URL(string: "https://staging.example/api")!, urlSession: session)

        try await store.createBatch(
            name: "December test batch",
            transportMode: "sea",
            notes: "isolated contract test",
            saleIDs: [101, 102],
            discounts: ["1001": 20.0, "1002": 0.0]
        )
        let request = try XCTUnwrap(OmaMockURLProtocol.capturedRequests.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        let discounts = try XCTUnwrap(json["shared_space_discounts"] as? [String: Double])

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/v1/batches")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ios-shipping-write-token")
        XCTAssertEqual(json["sale_ids"] as? [Int], [101, 102])
        XCTAssertEqual(discounts["1001"], 20.0)
        XCTAssertEqual(discounts["1002"], 0.0)
        XCTAssertNotNil(json["operation_id"] as? String)
    }

    func testDeliveryCreationSendsSelectedSalesAndCourierDetails() async throws {
        try SecureStore.save(Data("ios-delivery-write-token".utf8), account: "session")
        OmaMockURLProtocol.handler = { _ in (200, Data("{}".utf8)) }
        let store = OmaStore(baseURL: URL(string: "https://staging.example/api")!, urlSession: session)

        try await store.createDelivery(
            saleIDs: [201, 202],
            method: "courier",
            address: "12 Test Street",
            notes: "Call on arrival",
            courierName: "Test Courier",
            courierPhone: "08012345678"
        )
        let request = try XCTUnwrap(OmaMockURLProtocol.capturedRequests.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/v1/deliveries")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ios-delivery-write-token")
        XCTAssertEqual(json["sale_ids"] as? [Int], [201, 202])
        XCTAssertEqual(json["method"] as? String, "courier")
        XCTAssertEqual(json["delivery_address"] as? String, "12 Test Street")
        XCTAssertEqual(json["courier_name"] as? String, "Test Courier")
        XCTAssertEqual(json["courier_phone"] as? String, "08012345678")
    }

    func testDeliveryCompletionRequiresRecipientAndProofReferenceInPayload() async throws {
        try SecureStore.save(Data("ios-delivery-proof-token".utf8), account: "session")
        OmaMockURLProtocol.handler = { _ in (200, Data("{}".utf8)) }
        let store = OmaStore(baseURL: URL(string: "https://staging.example/api")!, urlSession: session)

        try await store.updateDelivery(
            303,
            status: "delivered",
            courierName: "Test Courier",
            courierPhone: "08012345678",
            recipientName: "Ada Customer",
            proofReference: "POD-303"
        )
        let request = try XCTUnwrap(OmaMockURLProtocol.capturedRequests.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/v1/deliveries/303/status")
        XCTAssertEqual(json["status"] as? String, "delivered")
        XCTAssertEqual(json["recipient_name"] as? String, "Ada Customer")
        XCTAssertEqual(json["proof_reference"] as? String, "POD-303")
    }
