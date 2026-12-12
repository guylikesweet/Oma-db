import XCTest
import Foundation
@testable import OmaSales

private final class OmaMockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data))?
    static var capturedRequests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let request = request as URLRequest? else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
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
