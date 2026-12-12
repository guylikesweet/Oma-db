import SwiftUI
import Foundation
import CryptoKit
import Security
import CoreFoundation
import LocalAuthentication
import Combine
import UIKit
import UserNotifications
import FirebaseCore
import FirebaseMessaging
import PhotosUI
import AVFoundation
import OmaSalesShared

private struct OmaAPIError: Error, LocalizedError {
    let message: String
    let statusCode: Int
    var errorDescription: String? { message }
}

enum SecureStore {
    static let service = "com.omagroup.salesapp.iospreview"

    static func save(_ value: Data, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = value
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    static func saveBiometric(_ value: Data, account: String) throws {
        let access = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
            .biometryCurrentSet,
            nil
        )!
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = value
        item[kSecAttrAccessControl as String] = access
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    static func readBiometric(_ account: String, context: LAContext) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func read(_ account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func remove(_ account: String) {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ] as CFDictionary)
    }
}

@MainActor
final class OmaStore: ObservableObject {
    @Published var user: [String: Any]?
    @Published var sales: [[String: Any]] = []
    @Published var products: [[String: Any]] = []
    @Published var batches: [[String: Any]] = []
    @Published var deliveries: [[String: Any]] = []
    @Published var readyDeliveries: [[String: Any]] = []
    @Published var deliverySuggestions: [[String: Any]] = []
    @Published var seaRates: [[String: Any]] = []
    @Published var airRates: [[String: Any]] = []
    @Published var users: [[String: Any]] = []
    @Published var profile: [String: Any] = [:]
    @Published var settings: [String: Any] = [:]
    @Published var auditEvents: [[String: Any]] = []
    @Published var stockEvents: [[String: Any]] = []
    @Published var notificationBatchID: Int?
    @Published var notificationChatMessageID: Int?
    @Published var messages: [[String: Any]] = []
    @Published var error: String?
    @Published var notice: String?
    @Published var offlineMode = false
    @Published var cachedChangeCount = 0

    let baseURL: URL
    private let urlSession: URLSession

    init(baseURL: URL? = nil, urlSession: URLSession = .shared) {
        let raw = ProcessInfo.processInfo.environment["OMA_API_BASE_URL"] ?? "https://oma-db.onrender.com/api"
        self.baseURL = baseURL ?? URL(string: raw)!
        self.urlSession = urlSession
    }

    var isAdmin: Bool { user?["is_admin"] as? Bool ?? false }
    var canUseBiometrics: Bool {
        guard SecureStore.read("biometric_enabled") != nil, SecureStore.read("biometric_username") != nil else { return false }
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }
    var writesAllowed: Bool {
        let enabled = ProcessInfo.processInfo.environment["OMA_ALLOW_PRODUCTION_WRITES"] == "true"
        return baseURL.host != "oma-db.onrender.com" || enabled
    }
    var username: String { user?["username"] as? String ?? "Staff" }

    private func operationKeychainAccount(for key: String) -> String {
        let ownerID = user?["id"] as? Int ?? 0
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return "pending_operation_\(ownerID)_\(digest)"
    }

    private func pendingOperationID(for key: String) -> String {
        let account = operationKeychainAccount(for: key)
        if let saved = SecureStore.read(account), let value = String(data: saved, encoding: .utf8), !value.isEmpty {
            return value
        }
        let value = UUID().uuidString
        try? SecureStore.save(Data(value.utf8), account: account)
        return value
    }

    private func completeOperation(for key: String) {
        SecureStore.remove(operationKeychainAccount(for: key))
    }
    var queuedSaleCount: Int { queuedSales().filter { ($0["status"] as? String) == "pending" }.count }
    var conflictedSaleCount: Int { queuedSales().filter { ($0["status"] as? String) == "conflict" || ($0["status"] as? String) == "account_mismatch" }.count }
    var offlineQueue: [[String: Any]] { queuedSales() }

    func retryQueuedSale(_ operationID: String) async {
        guard let currentUserID = user?["id"] as? Int else { return }
        var rows = queuedSales()
        for index in rows.indices where (rows[index]["operation_id"] as? String) == operationID {
            guard (rows[index]["owner_user_id"] as? Int) == currentUserID else { return }
            rows[index]["status"] = "pending"
            rows[index]["error"] = NSNull()
        }
        saveQueuedSales(rows)
        await refresh()
    }

    func discardQueuedSale(_ operationID: String) {
        let rows = queuedSales().filter { ($0["operation_id"] as? String) != operationID }
        saveQueuedSales(rows)
    }

    private var token: String? {
        SecureStore.read("session").flatMap { String(data: $0, encoding: .utf8) }
    }

    private func url(for path: String) -> URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        let pieces = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        let relativePath = String(pieces[0]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = basePath + "/" + relativePath
        components.query = pieces.count > 1 ? String(pieces[1]) : nil
        return components.url!
    }

    private func request(
        _ path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        authenticated: Bool = true
    ) async throws -> Any {
        var request = URLRequest(url: url(for: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated, let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = object?["error"] as? String ?? object?["message"] as? String ?? "Request failed (\(http.statusCode))."
            if http.statusCode == 401 {
                SecureStore.remove("session")
                user = nil
            }
            throw OmaAPIError(message: message, statusCode: http.statusCode)
        }
        return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    func biometricLogin(context: LAContext) async throws {
        guard let usernameData = SecureStore.read("biometric_username"),
              let username = String(data: usernameData, encoding: .utf8),
              let credentialData = SecureStore.readBiometric("biometric_credential", context: context),
              let credential = String(data: credentialData, encoding: .utf8) else {
            SecureStore.remove("biometric_credential")
            SecureStore.remove("biometric_username")
            SecureStore.remove("biometric_enabled")
            throw OmaAPIError(message: "Biometric sign-in is no longer available on this device. Sign in with your password to enable it again.", statusCode: 401)
        }
        let response = try await request("/v1/auth/biometric-login", method: "POST", body: [
            "username": username, "credential": credential
        ]) as? [String: Any] ?? [:]
        guard let newToken = response["token"] as? String else {
            throw OmaAPIError(message: "The server did not return a session token.", statusCode: 502)
        }
        try SecureStore.save(Data(newToken.utf8), account: "session")
        user = response["user"] as? [String: Any]
        await refresh()
    }

    func restoreSession() async {
        guard token != nil else { return }
        do {
            let response = try await request("/v1/auth/me") as? [String: Any] ?? [:]
            user = response["user"] as? [String: Any] ?? response
            await refresh()
        } catch {
            await logout()
        }
    }

    func login(username: String, password: String) async throws {
        let response = try await request(
            "/v1/auth/login",
            method: "POST",
            body: ["username": username, "password": password],
            authenticated: false
        ) as? [String: Any] ?? [:]
        guard let value = response["token"] as? String else {
            throw OmaAPIError(message: "The server did not return a sign-in token.", statusCode: 502)
        }
        try SecureStore.save(Data(value.utf8), account: "session")
        if let credential = response["biometric_credential"] as? String {
            do {
                try SecureStore.saveBiometric(Data(credential.utf8), account: "biometric_credential")
                try SecureStore.save(Data(username.utf8), account: "biometric_username")
                try SecureStore.save(Data([1]), account: "biometric_enabled")
            } catch {
                SecureStore.remove("biometric_credential")
                SecureStore.remove("biometric_username")
                SecureStore.remove("biometric_enabled")
            }
        }
        user = response["user"] as? [String: Any]
        await refresh()
    }

    func logout() async {
        if let pushToken = UserDefaults.standard.string(forKey: "oma_fcm_token") {
            _ = try? await request("/v1/notifications/unregister-device", method: "POST", body: ["token": pushToken])
        }
        SecureStore.remove("session")
        user = nil
        sales = []
        products = []
        batches = []
        deliveries = []
        readyDeliveries = []
        deliverySuggestions = []
        seaRates = []
        airRates = []
        profile = [:]
        settings = [:]
        users = []
        auditEvents = []
        stockEvents = []
        messages = []
        offlineMode = false
        notice = nil
        error = nil
    }

    private var cacheDirectory: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root.appendingPathComponent("OmaSales", isDirectory: true)
    }

    private func writeProtectedCache(_ object: Any, filename: String) {
        do {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: object)
            let url = cacheDirectory.appendingPathComponent(filename)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        } catch {
            self.error = "Could not save the protected offline cache: " + error.localizedDescription
        }
    }

    private func readProtectedCache(_ filename: String) -> Any? {
        let url = cacheDirectory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private func pullChangeFeed() async {
        let ownerID = user?["id"] as? Int ?? 0
        guard ownerID > 0 else { return }
        let cursorURL = cacheDirectory.appendingPathComponent("sync-cursor-\(ownerID).txt")
        let changesFilename = "changes-\(ownerID).json"
        let cursor = (try? String(contentsOf: cursorURL, encoding: .utf8)).flatMap(Int64.init) ?? 0
        var next = cursor
        var allChanges = (readProtectedCache(changesFilename) as? [[String: Any]]) ?? []
        var hasMore = true
        var pages = 0
        while hasMore && pages < 20 {
            do {
                let page = try await request("/v1/sync?cursor=\(next)&limit=500") as? [String: Any] ?? [:]
                let changes = page["changes"] as? [[String: Any]] ?? []
                allChanges.append(contentsOf: changes)
                if allChanges.count > 2000 { allChanges = Array(allChanges.suffix(2000)) }
                next = page["next_cursor"] as? Int64 ?? (page["next_cursor"] as? Int).map(Int64.init) ?? next
                hasMore = page["has_more"] as? Bool ?? false
                pages += 1
            } catch {
                break
            }
        }
        writeProtectedCache(allChanges, filename: changesFilename)
        cachedChangeCount = allChanges.count
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try? Data(String(next).utf8).write(to: cursorURL, options: .atomic)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: cursorURL.path)
    }

    private func fetchAllSales() async throws -> [[String: Any]] {
        var result: [[String: Any]] = []
        var offset = 0
        let pageSize = 500
        while true {
            let page = try await request("/v1/sales?limit=\(pageSize)&offset=\(offset)") as? [[String: Any]] ?? []
            result.append(contentsOf: page)
            offset += page.count
            if page.count < pageSize { break }
        }
        return result
    }

    func refresh() async {
        guard token != nil, user != nil else { return }
        await syncQueuedSales()
        do {
            await pullChangeFeed()
            sales = try await fetchAllSales()
            products = try await request("/v1/products") as? [[String: Any]] ?? []
            batches = try await request("/v1/batches") as? [[String: Any]] ?? []
            deliveries = try await request("/v1/deliveries") as? [[String: Any]] ?? []
            do { readyDeliveries = try await request("/v1/deliveries/ready") as? [[String: Any]] ?? [] } catch { notice = "Some business sections could not refresh; previously loaded data was kept." }
            do { deliverySuggestions = try await request("/v1/deliveries/suggestions") as? [[String: Any]] ?? [] } catch { notice = "Some business sections could not refresh; previously loaded data was kept." }
            do { seaRates = try await request("/v1/monthly-shipping-rates") as? [[String: Any]] ?? [] } catch { notice = "Some business sections could not refresh; previously loaded data was kept." }
            do { airRates = try await request("/v1/monthly-air-rates") as? [[String: Any]] ?? [] } catch { notice = "Some business sections could not refresh; previously loaded data was kept." }
            do { profile = try await request("/v1/profile") as? [String: Any] ?? [:] } catch { notice = "Some business sections could not refresh; previously loaded data was kept." }
            if var currentUser = user, let profileUsername = profile["username"] as? String {
                currentUser["username"] = profileUsername
                user = currentUser
            }
            do { settings = try await request("/v1/settings") as? [String: Any] ?? [:] } catch { notice = "Some business sections could not refresh; previously loaded data was kept." }
            if isAdmin {
                do { users = try await request("/v1/users") as? [[String: Any]] ?? [] } catch { notice = "Some business sections could not refresh; previously loaded data was kept." }
                do { auditEvents = try await request("/v1/audit?limit=100") as? [[String: Any]] ?? [] } catch { notice = "Some business sections could not refresh; previously loaded data was kept." }
            }
            do { stockEvents = try await request("/v1/stock-log") as? [[String: Any]] ?? [] } catch { notice = "Some business sections could not refresh; previously loaded data was kept." }
            messages = try await request("/v1/chat/messages?limit=100") as? [[String: Any]] ?? []
            writeProtectedCache([
                "owner_user_id": user?["id"] as? Int ?? 0,
                "sales": sales, "products": products, "batches": batches,
                "deliveries": deliveries, "ready_deliveries": readyDeliveries, "delivery_suggestions": deliverySuggestions, "sea_rates": seaRates, "air_rates": airRates, "profile": profile, "settings": settings, "users": users, "audit_events": auditEvents, "stock_events": stockEvents, "messages": messages, "cached_at": Date().timeIntervalSince1970
            ], filename: "snapshot.json")
            offlineMode = false
            error = nil
            if let pushToken = UserDefaults.standard.string(forKey: "oma_fcm_token") {
                await registerPushToken(pushToken)
            }
        } catch {
            if let cached = readProtectedCache("snapshot.json") as? [String: Any],
               let cachedOwnerID = cached["owner_user_id"] as? Int,
               cachedOwnerID == (user?["id"] as? Int ?? -1) {
                sales = cached["sales"] as? [[String: Any]] ?? []
                products = cached["products"] as? [[String: Any]] ?? []
                batches = cached["batches"] as? [[String: Any]] ?? []
                deliveries = cached["deliveries"] as? [[String: Any]] ?? []
                readyDeliveries = cached["ready_deliveries"] as? [[String: Any]] ?? []
                deliverySuggestions = cached["delivery_suggestions"] as? [[String: Any]] ?? []
                seaRates = cached["sea_rates"] as? [[String: Any]] ?? []
                airRates = cached["air_rates"] as? [[String: Any]] ?? []
                profile = cached["profile"] as? [String: Any] ?? [:]
                settings = cached["settings"] as? [String: Any] ?? [:]
                users = cached["users"] as? [[String: Any]] ?? []
                auditEvents = cached["audit_events"] as? [[String: Any]] ?? []
                stockEvents = cached["stock_events"] as? [[String: Any]] ?? []
                messages = cached["messages"] as? [[String: Any]] ?? []
                offlineMode = true
            }
            offlineMode = true
            self.error = error.localizedDescription
        }
    }

    func registerPushToken(_ token: String) async {
        guard !token.isEmpty else { return }
        _ = try? await request("/v1/notifications/register-device", method: "POST", body: [
            "token": token, "platform": "ios", "notification_channel_version": "native-ios-1"
        ])
    }

    func chatAttachmentData(messageID: Int) async throws -> Data {
        guard let token else { throw OmaAPIError(message: "Sign in again to view this attachment.", statusCode: 401) }
        var request = URLRequest(url: url(for: "/v1/chat/messages/\(messageID)/attachment"))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OmaAPIError(message: "This photo has expired or is unavailable.", statusCode: (response as? HTTPURLResponse)?.statusCode ?? 502)
        }
        return data
    }

    func chatAudioURL(messageID: Int) async throws -> URL {
        let result = try await request("/v1/chat/messages/\(messageID)/audio-token") as? [String: Any] ?? [:]
        guard let raw = result["url"] as? String,
              let returned = URLComponents(string: raw) else {
            throw OmaAPIError(message: "The voice note link is unavailable.", statusCode: 502)
        }
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.path = returned.path
        components.query = returned.query
        guard let resolved = components.url else {
            throw OmaAPIError(message: "The voice note link is invalid.", statusCode: 502)
        }
        return resolved
    }

    func refreshChat() async {
        guard token != nil, user != nil else { return }
        do {
            let latest = try await request("/v1/chat/messages?limit=100") as? [[String: Any]] ?? []
            let latestIDs = Set(latest.compactMap { $0["id"] as? Int })
            let older = messages.filter { !latestIDs.contains($0["id"] as? Int ?? -1) }
            messages = older + latest
            self.error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadOlderChatMessages() async {
        guard let beforeID = messages.first?["id"] as? Int else { return }
        do {
            let older = try await request("/v1/chat/messages?limit=100&before_id=\(beforeID)") as? [[String: Any]] ?? []
            let existing = Set(messages.compactMap { $0["id"] as? Int })
            messages = older.filter { !existing.contains($0["id"] as? Int ?? -1) } + messages
            self.error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func sendChat(_ content: String, photo: Data? = nil, audio: Data? = nil, filename: String? = nil, mimeType: String? = nil, replyToID: Int? = nil) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        var body: [String: Any] = [
            "content": content,
            "client_operation_id": UUID().uuidString,
            "local_annie": false
        ]
        if let replyToID, replyToID > 0 { body["reply_to_id"] = replyToID }
        if let photo {
            body["attachment_base64"] = photo.base64EncodedString()
            body["attachment_filename"] = filename ?? "chat-photo.jpg"
        }
        if let audio {
            body["audio_base64"] = audio.base64EncodedString()
            body["audio_filename"] = filename ?? "voice-note.m4a"
            body["audio_mimetype"] = mimeType ?? "audio/mp4"
        }
        _ = try await request("/v1/chat/messages", method: "POST", body: body)
        await refresh()
    }

    func updateChatMessage(_ messageID: Int, content: String) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        _ = try await request("/v1/chat/messages/\(messageID)", method: "PATCH", body: ["content": content.trimmingCharacters(in: .whitespacesAndNewlines)])
        await refresh()
    }

    func deleteChatMessage(_ messageID: Int) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        _ = try await request("/v1/chat/messages/\(messageID)", method: "DELETE", body: [:])
        await refresh()
    }

    func reactChatMessage(_ messageID: Int, emoji: String, add: Bool = true) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        _ = try await request("/v1/chat/messages/\(messageID)/react", method: add ? "POST" : "DELETE", body: ["emoji": emoji])
        await refresh()
    }

    func receiptPDF(saleID: Int) async throws -> URL {
        guard let token else { throw OmaAPIError(message: "Sign in again to download a receipt.", statusCode: 401) }
        var request = URLRequest(url: url(for: "/v1/sales/\(saleID)/receipt.pdf"))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OmaAPIError(message: "The server could not generate this receipt.", statusCode: (response as? HTTPURLResponse)?.statusCode ?? 502)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("OmaSales-Receipt-\(saleID).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    func paymentReceiptPNG(saleID: Int, paymentID: Int) async throws -> URL {
        guard let token else { throw OmaAPIError(message: "Sign in again to download a payment receipt.", statusCode: 401) }
        let path = "/v1/sales/\(saleID)/payments/\(paymentID)/receipt.png"
        var request = URLRequest(url: url(for: path))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OmaAPIError(message: "The server could not generate this payment receipt.", statusCode: (response as? HTTPURLResponse)?.statusCode ?? 502)
        }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("OmaSales-PaymentReceipt-\(paymentID).png")
        try data.write(to: destination, options: .atomic)
        return destination
    }

    func paymentLedger(saleID: Int) async throws -> [String: Any] {
        try await request("/v1/sales/\(saleID)/payments") as? [String: Any] ?? [:]
    }

    func recordPayment(saleID: Int, amount: String, reference: String, sessionID: String) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        _ = try await request("/v1/sales/\(saleID)/payments", method: "POST", body: [
            "amount": amount,
            "transaction_reference": reference,
            "session_id": sessionID.isEmpty ? NSNull() : sessionID as Any,
            "verification_confirmed": true
        ])
        await refresh()
    }

    func voidPayment(saleID: Int, paymentID: Int, reason: String) async throws {
        guard writesAllowed && isAdmin else { throw OmaAPIError(message: "Administrator access and a staging API are required.", statusCode: 403) }
        _ = try await request("/v1/sales/\(saleID)/payments/\(paymentID)/void", method: "POST", body: ["reason": reason])
        await refresh()
    }

    func createSale(_ payload: [String: Any]) async throws -> Bool {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        do {
            _ = try await request("/v1/sales", method: "POST", body: payload)
            await refresh()
            return false
        } catch let apiError as OmaAPIError {
            if apiError.statusCode < 500 && apiError.statusCode != 408 && apiError.statusCode != 429 { throw apiError }
            try queueSale(payload)
            return true
        } catch {
            try queueSale(payload)
            return true
        }
    }

    private func queuedSales() -> [[String: Any]] {
        guard let data = SecureStore.read("offline-sales"),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows
    }

    private func queueSale(_ payload: [String: Any]) throws {
        guard let ownerUserID = user?["id"] as? Int, ownerUserID > 0 else {
            throw OmaAPIError(message: "Sign in again before saving an offline sale. The staff account could not be verified.", statusCode: 401)
        }
        var rows = queuedSales()
        let operationID = payload["operation_id"] as? String ?? UUID().uuidString
        guard !rows.contains(where: { ($0["operation_id"] as? String) == operationID }) else { return }
        let queuedPayload = payload.merging(["offline_origin": true]) { _, new in new }
        var entry: [String: Any] = [
            "operation_id": operationID,
            "owner_user_id": ownerUserID,
            "payload": queuedPayload,
            "status": "pending",
            "queued_at": Date().timeIntervalSince1970
        ]
        entry["error"] = NSNull()
        rows.append(entry)
        saveQueuedSales(rows)
        notice = "Sale saved securely for this staff account. It will sync when the phone reconnects."
    }

    private func saveQueuedSales(_ rows: [[String: Any]]) {
        objectWillChange.send()
        if let data = try? JSONSerialization.data(withJSONObject: rows) {
            try? SecureStore.save(data, account: "offline-sales")
        }
    }

    func syncQueuedSales() async {
        guard writesAllowed else { return }
        let rows = queuedSales()
        let currentUserID = user?["id"] as? Int ?? 0
        var remaining: [[String: Any]] = []
        for (index, originalEntry) in rows.enumerated() {
            var entry = originalEntry
            if (entry["status"] as? String) == "conflict" {
                remaining.append(entry)
                continue
            }
            let ownerUserID = entry["owner_user_id"] as? Int ?? 0
            if currentUserID <= 0 || ownerUserID != currentUserID {
                entry["status"] = "account_mismatch"
                entry["error"] = "This sale belongs to another staff account. Sign in as the original account to sync it."
                remaining.append(entry)
                continue
            }
            if (entry["status"] as? String) == "account_mismatch" {
                entry["status"] = "pending"
                entry["error"] = NSNull()
            }
            guard let payload = entry["payload"] as? [String: Any] else {
                entry["status"] = "conflict"
                entry["error"] = "Queued sale payload is missing."
                remaining.append(entry)
                continue
            }
            do {
                _ = try await request("/v1/sales", method: "POST", body: payload)
            } catch let apiError as OmaAPIError {
                if (400..<500).contains(apiError.statusCode) && apiError.statusCode != 408 && apiError.statusCode != 429 {
                    var conflict = entry
                    conflict["status"] = "conflict"
                    conflict["error"] = apiError.message
                    remaining.append(conflict)
                    continue
                }
                remaining.append(contentsOf: rows[index...])
                break
            } catch {
                remaining.append(contentsOf: rows[index...])
                break
            }
        }
        saveQueuedSales(remaining)
    }

    func updateProfile(username: String, photoBase64: String? = nil) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        var body: [String: Any] = ["username": username]
        if let photoBase64 { body["profile_photo_base64"] = photoBase64 }
        _ = try await request("/v1/profile", method: "PATCH", body: body)
        if SecureStore.read("biometric_enabled") != nil {
            try? SecureStore.save(Data(username.utf8), account: "biometric_username")
        }
        await refresh()
    }

    func changePassword(current: String, next: String) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        let result = try await request("/v1/auth/change-password", method: "POST", body: [
            "current_password": current, "new_password": next
        ]) as? [String: Any] ?? [:]
        if let newToken = result["token"] as? String {
            try SecureStore.save(Data(newToken.utf8), account: "session")
        }
        SecureStore.remove("biometric_credential")
        SecureStore.remove("biometric_username")
        SecureStore.remove("biometric_enabled")
    }

    func updateSettings(_ values: [String: Any]) async throws {
        guard writesAllowed && isAdmin else { throw OmaAPIError(message: "Administrator access and a staging API are required.", statusCode: 403) }
        var body = values
        body["operation_id"] = UUID().uuidString
        _ = try await request("/v1/settings", method: "PUT", body: body)
        await refresh()
    }

    func createUser(username: String, password: String, role: String) async throws {
        guard writesAllowed && isAdmin else { throw OmaAPIError(message: "Administrator access and a staging API are required.", statusCode: 403) }
        _ = try await request("/v1/users", method: "POST", body: [
            "operation_id": UUID().uuidString, "username": username, "password": password, "role": role
        ])
        await refresh()
    }

    func updateUser(_ id: Int, values: [String: Any]) async throws {
        guard writesAllowed && isAdmin else { throw OmaAPIError(message: "Administrator access and a staging API are required.", statusCode: 403) }
        var body = values
        body["operation_id"] = UUID().uuidString
        _ = try await request("/v1/users/\(id)", method: "PATCH", body: body)
        await refresh()
    }

    func deleteUser(_ id: Int) async throws {
        guard writesAllowed && isAdmin else { throw OmaAPIError(message: "Administrator access and a staging API are required.", statusCode: 403) }
        _ = try await request("/v1/users/\(id)", method: "DELETE")
        await refresh()
    }

    func salesReport(startDate: String, endDate: String) async throws -> [String: Any] {
        try await request("/v1/reports/sales?start_date=\(startDate)&end_date=\(endDate)") as? [String: Any] ?? [:]
    }

    func shippingReport() async throws -> [[String: Any]] {
        try await request("/v1/reports/shipping") as? [[String: Any]] ?? []
    }

    func inventoryReport() async throws -> [[String: Any]] {
        try await request("/v1/reports/inventory") as? [[String: Any]] ?? []
    }

    func createProduct(values: [String: Any]) async throws -> [String: Any] {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        var body = values
        body["operation_id"] = UUID().uuidString
        let result = try await request("/v1/products", method: "POST", body: body)
        guard let product = result as? [String: Any] else {
            throw OmaAPIError(message: "The server did not return the created product.", statusCode: 502)
        }
        await refresh()
        return product
    }

    func uploadProductImage(_ id: Int, data: Data, filename: String) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        guard data.count <= 2 * 1024 * 1024 else {
            throw OmaAPIError(message: "Product photo must be 2 MB or smaller.", statusCode: 413)
        }
        _ = try await request("/v1/products/\(id)/image", method: "POST", body: [
            "image_base64": data.base64EncodedString(),
            "mimetype": "image/jpeg",
            "filename": filename
        ])
        await refresh()
    }

    func productImageData(_ id: Int) async throws -> Data {
        guard let token else { throw OmaAPIError(message: "Sign in again to view product photos.", statusCode: 401) }
        var imageRequest = URLRequest(url: url(for: "/v1/products/\(id)/image"))
        imageRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await urlSession.data(for: imageRequest)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OmaAPIError(message: "This product photo is unavailable.", statusCode: (response as? HTTPURLResponse)?.statusCode ?? 502)
        }
        return data
    }

    func adjustStock(productID: Int, change: Int, reason: String) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        _ = try await request("/v1/stock/adjust", method: "POST", body: [
            "operation_id": UUID().uuidString, "product_id": productID,
            "change_qty": change, "reason": reason
        ])
        await refresh()
    }

    func notificationDiagnostic() async throws -> [String: Any] {
        try await request("/v1/notifications/diagnostic") as? [String: Any] ?? [:]
    }

    func createBatch(name: String, transportMode: String, notes: String, saleIDs: [Int], discounts: [String: Any]) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        let discountSignature = discounts.keys.sorted().map { key in "\(key)=\(String(describing: discounts[key] ?? ""))" }.joined(separator: ",")
        let operationKey = "create-batch|\(name)|\(transportMode)|\(notes)|\(saleIDs.sorted().map { String($0) }.joined(separator: ","))|\(discountSignature)"
        let operationID = pendingOperationID(for: operationKey)
        _ = try await request("/v1/batches", method: "POST", body: [
            "operation_id": operationID,
            "name": name,
            "transport_mode": transportMode,
            "notes": notes,
            "sale_ids": saleIDs,
            "shared_space_discounts": discounts
        ])
        completeOperation(for: operationKey)
        await refresh()
    }

    func createSeaRate(_ rate: String) async throws {
        guard writesAllowed && isAdmin else { throw OmaAPIError(message: "Administrator access and a staging API are required.", statusCode: 403) }
        let operationKey = "create-sea-rate|\(rate)"
        _ = try await request("/v1/monthly-shipping-rates", method: "POST", body: [
            "operation_id": pendingOperationID(for: operationKey), "rate_per_cbm": rate
        ])
        completeOperation(for: operationKey)
        await refresh()
    }

    func createAirRate(type: String, rate: String) async throws {
        guard writesAllowed && isAdmin else { throw OmaAPIError(message: "Administrator access and a staging API are required.", statusCode: 403) }
        let operationKey = "create-air-rate|\(type)|\(rate)"
        _ = try await request("/v1/monthly-air-rates", method: "POST", body: [
            "operation_id": pendingOperationID(for: operationKey), "rate_type": type, "rate_per_kg": rate
        ])
        completeOperation(for: operationKey)
        await refresh()
    }

    func settleShipping(saleID: Int) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        let operationKey = "settle-shipping|\(saleID)"
        _ = try await request("/v1/sales/\(saleID)/settle-shipping", method: "POST", body: [
            "operation_id": pendingOperationID(for: operationKey)
        ])
        completeOperation(for: operationKey)
        await refresh()
    }

    func saleDetail(_ id: Int) async throws -> [String: Any] {
        try await request("/v1/sales/\(id)") as? [String: Any] ?? [:]
    }

    func batchDetail(_ id: Int) async throws -> [String: Any] {
        try await request("/v1/batches/\(id)") as? [String: Any] ?? [:]
    }

    func batchReminders(_ id: Int) async throws -> [[String: Any]] {
        try await request("/v1/batches/\(id)/payment-reminders") as? [[String: Any]] ?? []
    }

    func batchArrivalNotices(_ id: Int) async throws -> [[String: Any]] {
        try await request("/v1/batches/\(id)/arrival-notices") as? [[String: Any]] ?? []
    }

    func createDelivery(saleIDs: [Int], method: String, address: String, notes: String, courierName: String, courierPhone: String) async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        let operationKey = "create-delivery|\(saleIDs.sorted().map { String($0) }.joined(separator: ","))|\(method)|\(address)|\(notes)|\(courierName)|\(courierPhone)"
        _ = try await request("/v1/deliveries", method: "POST", body: [
            "operation_id": pendingOperationID(for: operationKey),
            "sale_ids": saleIDs,
            "method": method,
            "delivery_address": address,
            "notes": notes,
            "courier_name": courierName,
            "courier_phone": courierPhone
        ])
        completeOperation(for: operationKey)
        await refresh()
    }

    func arriveBatch(_ id: Int) async throws {
        guard writesAllowed && isAdmin else { throw OmaAPIError(message: "Administrator access and a staging API are required.", statusCode: 403) }
        let operationKey = "arrive-batch|\(id)"
        _ = try await request("/v1/batches/\(id)/arrive", method: "POST", body: [
            "operation_id": pendingOperationID(for: operationKey)
        ])
        completeOperation(for: operationKey)
        await refresh()
    }

    func undoBatchArrival(_ id: Int) async throws {
        guard writesAllowed && isAdmin else { throw OmaAPIError(message: "Administrator access and a staging API are required.", statusCode: 403) }
        let operationKey = "undo-arrive-batch|\(id)"
        _ = try await request("/v1/batches/\(id)/undo-arrival", method: "POST", body: [
            "operation_id": pendingOperationID(for: operationKey)
        ])
        completeOperation(for: operationKey)
        await refresh()
    }

    func prepareDeliveryLabel(_ id: Int, weightKg: String, dimensions: String, remarks: String) async throws -> URL {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        let operationKey = "delivery-label|\(id)|\(weightKg)|\(dimensions)|\(remarks)"
        _ = try await request("/v1/deliveries/\(id)/label", method: "POST", body: [
            "operation_id": pendingOperationID(for: operationKey),
            "package_weight_kg": weightKg,
            "package_dimensions": dimensions,
            "remarks": remarks
        ])
        guard let token else { throw OmaAPIError(message: "Sign in again to download the delivery label.", statusCode: 401) }
        var download = URLRequest(url: url(for: "/v1/deliveries/\(id)/label.pdf"))
        download.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await urlSession.data(for: download)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OmaAPIError(message: "The server could not generate this delivery label.", statusCode: (response as? HTTPURLResponse)?.statusCode ?? 502)
        }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("OmaSales-DeliveryLabel-\(id).pdf")
        try data.write(to: destination, options: .atomic)
        completeOperation(for: operationKey)
        return destination
    }

    func updateDelivery(_ id: Int, status: String, courierName: String = "", courierPhone: String = "", recipientName: String = "", proofReference: String = "", failureReason: String = "", historyNote: String = "") async throws {
        guard writesAllowed else { throw OmaAPIError(message: "Production is read-only in this preview.", statusCode: 403) }
        let operationKey = "delivery-status|\(id)|\(status)|\(courierName)|\(courierPhone)|\(recipientName)|\(proofReference)|\(failureReason)|\(historyNote)"
        _ = try await request("/v1/deliveries/\(id)/status", method: "POST", body: [
            "operation_id": pendingOperationID(for: operationKey),
            "status": status,
            "courier_name": courierName,
            "courier_phone": courierPhone,
            "recipient_name": recipientName,
            "proof_reference": proofReference,
            "failure_reason": failureReason,
            "history_note": historyNote
        ])
        completeOperation(for: operationKey)
        await refresh()
    }
}

extension Notification.Name {
    static let omaFCMToken = Notification.Name("omaFCMToken")
    static let omaNotificationOpened = Notification.Name("omaNotificationOpened")
}

final class OmaAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, MessagingDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        guard Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") != nil else {
            return true
        }
        FirebaseApp.configure()
        Messaging.messaging().delegate = self
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            DispatchQueue.main.async { application.registerForRemoteNotifications() }
        }
        return true
        #endif
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken, !fcmToken.isEmpty else { return }
        UserDefaults.standard.set(fcmToken, forKey: "oma_fcm_token")
        NotificationCenter.default.post(name: .omaFCMToken, object: fcmToken)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let raw = response.notification.request.content.userInfo
        let payload = (raw["data"] as? [AnyHashable: Any]) ?? raw
        var safePayload: [String: Any] = [:]
        for (key, value) in payload {
            guard let key = key as? String else { continue }
            if value is String || value is NSNumber { safePayload[key] = value }
        }
        UserDefaults.standard.set(safePayload, forKey: "oma_pending_notification")
        NotificationCenter.default.post(name: .omaNotificationOpened, object: safePayload)
        completionHandler()
    }
}

@main
struct OmaSalesApp: App {
    @UIApplicationDelegateAdaptor(OmaAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = OmaStore()
    var body: some Scene {
        WindowGroup {
            OmaRootView()
                .environmentObject(store)
                .task { await store.restoreSession() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await store.refresh() } }
                }
                .onReceive(NotificationCenter.default.publisher(for: .omaFCMToken)) { notification in
                    if let token = notification.object as? String {
                        Task { await store.registerPushToken(token) }
                    }
                }
        }
    }
}

enum OmaNotificationRoute: Equatable {
    case shipping(Int)
    case chat(Int?)
    case delivery
    case dashboard

    static func parse(_ payload: [String: Any]) -> OmaNotificationRoute {
        let type = (payload["type"] as? String ?? payload["notification_type"] as? String ?? "").lowercased()
        let batchID = (payload["batch_id"] as? Int)
            ?? Int(payload["batch_id"] as? String ?? "")
            ?? (payload["shipment_batch_id"] as? Int)
            ?? Int(payload["shipment_batch_id"] as? String ?? "")
        let messageID = (payload["message_id"] as? Int)
            ?? Int(payload["message_id"] as? String ?? "")
            ?? (payload["chat_message_id"] as? Int)
            ?? Int(payload["chat_message_id"] as? String ?? "")
        if let batchID { return .shipping(batchID) }
        if messageID != nil || type.contains("chat") { return .chat(messageID) }
        if type.contains("delivery") { return .delivery }
        return .dashboard
    }
}

private struct OmaRootView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var selectedTab = "dashboard"
    var body: some View {
        Group {
            if store.user == nil {
                OmaLoginView()
            } else {
                TabView(selection: $selectedTab) {
                    OmaDashboardView().tabItem { Label("Home", systemImage: "house") }.tag("dashboard")
                    OmaProductsView().tabItem { Label("Products", systemImage: "shippingbox") }.tag("products")
                    OmaSalesView().tabItem { Label("Sales", systemImage: "cart") }.tag("sales")
                    OmaShippingView().tabItem { Label("Shipping", systemImage: "shippingbox.and.arrow.backward") }.tag("shipping")
                    OmaDeliveryView().tabItem { Label("Delivery", systemImage: "truck.box") }.tag("delivery")
                    OmaChatView().tabItem { Label("Team chat", systemImage: "bubble.left.and.bubble.right") }.tag("chat")
                    OmaMoreView().tabItem { Label("More", systemImage: "ellipsis.circle") }.tag("more")
                }
                .tint(Color(red: 0.03, green: 0.45, blue: 0.29))
                .onReceive(NotificationCenter.default.publisher(for: .omaNotificationOpened)) { notification in
                    if let data = notification.object as? [String: Any] { routeNotification(data) }
                }
            }
        }
        .onAppear { processPendingNotificationIfSignedIn() }
        .onChange(of: store.user?["id"] as? Int) { _, userID in
            if userID != nil { processPendingNotificationIfSignedIn() }
        }
    }

    private func processPendingNotificationIfSignedIn() {
        guard store.user != nil,
              let data = UserDefaults.standard.dictionary(forKey: "oma_pending_notification") as? [String: Any] else { return }
        routeNotification(data)
    }

    private func routeNotification(_ data: [String: Any]) {
        switch OmaNotificationRoute.parse(data) {
        case .shipping(let batchID):
            store.notificationBatchID = batchID
            selectedTab = "shipping"
        case .chat(let messageID):
            store.notificationChatMessageID = messageID
            selectedTab = "chat"
        case .delivery:
            selectedTab = "delivery"
        case .dashboard:
            selectedTab = "dashboard"
        }
        UserDefaults.standard.removeObject(forKey: "oma_pending_notification")
    }
}

private struct OmaLoginView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var biometricBusy = false
    var body: some View {
        VStack(spacing: 16) {
            Text("OmaSales").font(.largeTitle.bold())
            TextField("Username", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
            SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
            Button(busy ? "Signing in…" : "Sign in") {
                Task {
                    busy = true
                    defer { busy = false }
                    do { try await store.login(username: username, password: password); password = "" }
                    catch { store.error = error.localizedDescription }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || username.isEmpty || password.isEmpty)
            if store.canUseBiometrics {
                Button(biometricBusy ? "Verifying…" : "Sign in with Face ID / Touch ID") {
                    let context = LAContext()
                    context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Sign in to OmaSales") { success, authError in
                        guard success else {
                            Task { @MainActor in store.error = authError?.localizedDescription ?? "Biometric verification was cancelled." }
                            return
                        }
                        Task { @MainActor in
                            biometricBusy = true
                            defer { biometricBusy = false }
                            do { try await store.biometricLogin(context: context) }
                            catch { store.error = error.localizedDescription }
                        }
                    }
                }
                .disabled(biometricBusy)
            }
            if let error = store.error { Text(error).foregroundStyle(.red).font(.caption) }
        }
        .padding(24)
    }
}

private struct OmaDashboardView: View {
    @EnvironmentObject private var store: OmaStore
    private var salesTotal: Double {
        store.sales.reduce(0) { $0 + (($1["total_amount"] as? NSNumber)?.doubleValue ?? 0) }
    }
    private var paidCount: Int {
        store.sales.filter { ($0["payment_status"] as? String ?? "").lowercased() == "paid" }.count
    }
    private var inTransitCount: Int {
        store.batches.filter { ($0["status"] as? String ?? "").localizedCaseInsensitiveContains("transit") }.count
    }
    private var openDeliveries: Int {
        store.deliveries.filter { !($0["status"] as? String ?? "").localizedCaseInsensitiveContains("delivered") }.count
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    OmaMetricCard(title: "Recent sales", value: String(store.sales.count), symbol: "cart")
                    OmaMetricCard(title: "Sales value loaded", value: money(salesTotal), symbol: "nairasign.circle")
                    OmaMetricCard(title: "Fully paid", value: String(paidCount), symbol: "checkmark.circle")
                    OmaMetricCard(title: "Products", value: String(store.products.count), symbol: "shippingbox")
                    OmaMetricCard(title: "In-transit batches", value: String(inTransitCount), symbol: "airplane")
                    OmaMetricCard(title: "Open deliveries", value: String(openDeliveries), symbol: "truck.box")
                }
                .padding()
                if store.offlineMode {
                    Label("Showing protected offline data for this staff account", systemImage: "wifi.slash")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                }
            }
            .navigationTitle("OmaSales")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .refreshable { await store.refresh() }
        }
    }
    private func money(_ value: Double) -> String {
        "₦" + NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
    }
}

private struct OmaMetricCard: View {
    let title: String
    let value: String
    let symbol: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Color(red: 0.03, green: 0.45, blue: 0.29))
            Text(value).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 105, alignment: .leading)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct OmaProductsView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var showNewProduct = false
    @State private var selectedProduct: [String: Any]?
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.red) }
                ForEach(store.products.indices, id: \.self) { index in
                    OmaProductRow(product: store.products[index]) {
                        selectedProduct = store.products[index]
                    }
                }
            }
            .navigationTitle("Products")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNewProduct = true } label: { Image(systemName: "plus") }
                        .disabled(!store.writesAllowed)
                }
            }
            .refreshable { await store.refresh() }
            .sheet(isPresented: $showNewProduct) { OmaNewProductView() }
            .sheet(isPresented: Binding(get: { selectedProduct != nil }, set: { if !$0 { selectedProduct = nil } })) {
                if let selectedProduct { OmaProductDetailView(product: selectedProduct) }
            }
        }
    }
}

private struct OmaProductDetailView: View {
    @EnvironmentObject private var store: OmaStore
    @Environment(\.dismiss) private var dismiss
    let product: [String: Any]
    @State private var imageData: Data?
    @State private var showAdjustment = false

    private var productID: Int { product["id"] as? Int ?? 0 }
    private var numberFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        return formatter
    }
    private func amount(_ key: String) -> String {
        let value = (product[key] as? NSNumber)?.doubleValue
            ?? Double(product[key] as? String ?? "") ?? 0
        return "₦" + (numberFormatter.string(from: NSNumber(value: value)) ?? "0")
    }
    private func measurement(_ key: String, suffix: String) -> String {
        let value = (product[key] as? NSNumber)?.doubleValue
            ?? Double(product[key] as? String ?? "") ?? 0
        return "\(numberFormatter.string(from: NSNumber(value: value)) ?? "0") \(suffix)"
    }

    var body: some View {
        NavigationStack {
            List {
                if let imageData, let image = UIImage(data: imageData) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity).listRowInsets(EdgeInsets())
                }
                Section("Product") {
                    LabeledContent("Name", value: product["name"] as? String ?? "—")
                    LabeledContent("SKU", value: product["sku"] as? String ?? "—")
                    LabeledContent("Selling price", value: amount("selling_price"))
                    LabeledContent("Available stock", value: String(product["stock"] as? Int ?? 0))
                    LabeledContent("Stock status", value: {
                        let stock = product["stock"] as? Int ?? 0
                        return stock <= 0 ? "Out of stock" : (stock <= 4 ? "Low stock" : "In stock")
                    }())
                }
                Section("Shipping measurements") {
                    LabeledContent("Dimensions", value: "\(measurement("length_cm", suffix: "cm")) × \(measurement("width_cm", suffix: "cm")) × \(measurement("height_cm", suffix: "cm"))")
                    LabeledContent("Actual weight", value: measurement("actual_weight_kg", suffix: "kg"))
                    LabeledContent("Volume", value: measurement("cbm", suffix: "CBM"))
                    LabeledContent("Volumetric weight", value: measurement("volumetric_kg", suffix: "kg"))
                }
                if store.isAdmin {
                    Section("Internal costing · administrator only") {
                        LabeledContent("Supplier cost", value: amount("supplier_cost"))
                        LabeledContent("Inbound shipping", value: amount("inbound_shipping_cost"))
                        LabeledContent("Landed cost", value: amount("cost"))
                        LabeledContent("Markup", value: measurement("markup_percent", suffix: "%"))
                    }
                }
                Section {
                    Button("Adjust stock") { showAdjustment = true }
                        .disabled(!store.writesAllowed)
                }
            }
            .navigationTitle("Product details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
            .task {
                guard product["has_image"] as? Bool == true else { return }
                imageData = try? await store.productImageData(productID)
            }
            .sheet(isPresented: $showAdjustment) {
                OmaStockAdjustmentView(product: product)
            }
        }
    }
}

private struct OmaProductRow: View {
    @EnvironmentObject private var store: OmaStore
    let product: [String: Any]
    let onAdjust: () -> Void
    @State private var imageData: Data?
    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let imageData, let image = UIImage(data: imageData) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "shippingbox").resizable().scaledToFit().padding(12)
                        .foregroundStyle(.secondary).background(.quaternary)
                }
            }
            .frame(width: 62, height: 62).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(product["name"] as? String ?? "Product").font(.headline)
                Text("SKU: \(product["sku"] as? String ?? "—")").font(.caption).foregroundStyle(.secondary)
                Text("Stock: \(product["stock"] as? Int ?? 0) · ₦\(product["selling_price"] as? String ?? String(describing: product["selling_price"] ?? "—"))")
                    .font(.caption)
                if store.isAdmin, let cost = product["cost"] {
                    Text("Internal cost: ₦\(String(describing: cost))").font(.caption2).foregroundStyle(.secondary)
                }
                Button("Adjust stock") { onAdjust() }.font(.caption).disabled(!store.writesAllowed)
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .task(id: product["id"] as? Int) {
            guard product["has_image"] as? Bool == true, let id = product["id"] as? Int else { return }
            imageData = try? await store.productImageData(id)
        }
    }
}

private struct OmaNewProductView: View {
    @EnvironmentObject private var store: OmaStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var sku = ""
    @State private var sellingPrice = ""
    @State private var cost = ""
    @State private var stock = "0"
    @State private var photoSelection: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                productFields
                if let error { Text(error).foregroundStyle(.red) }
                Button(busy ? "Saving…" : "Create product") {
                    Task { await saveProduct() }
                }
                .disabled(!store.writesAllowed || busy || name.trimmingCharacters(in: .whitespaces).isEmpty || sellingPrice.isEmpty)
            }
            .navigationTitle("New product")
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
            .onChange(of: photoSelection) { _, selection in
                guard let selection else { return }
                Task { await loadPhoto(selection) }
            }
        }
    }

    @ViewBuilder
    private var productFields: some View {
        TextField("Product name", text: $name)
        TextField("SKU (optional)", text: $sku)
        TextField("Selling price", text: $sellingPrice).keyboardType(.decimalPad)
        if store.isAdmin {
            TextField("Internal cost (admin only)", text: $cost).keyboardType(.decimalPad)
        }
        TextField("Opening stock", text: $stock).keyboardType(.numberPad)
        PhotosPicker(selection: $photoSelection, matching: .images) {
            Label("Product photo (optional)", systemImage: "photo")
        }
        if let photoData, let image = UIImage(data: photoData) {
            Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 150)
        }
    }

    @MainActor
    private func saveProduct() async {
        busy = true
        defer { busy = false }
        guard let price = Double(sellingPrice), price > 0,
              let stockValue = Int(stock), stockValue >= 0 else {
            error = "Enter a valid selling price and non-negative stock quantity."
            return
        }
        var values: [String: Any] = [
            "name": name,
            "sku": sku,
            "selling_price": price,
            "stock": stockValue
        ]
        if store.isAdmin, let costValue = Double(cost) {
            values["cost"] = costValue
        }
        do {
            let product = try await store.createProduct(values: values)
            if let photoData, let id = product["id"] as? Int {
                try await store.uploadProductImage(id, data: photoData, filename: "product-photo.jpg")
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    @MainActor
    private func loadPhoto(_ selection: PhotosPickerItem) async {
        do {
            guard let data = try await selection.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let jpeg = image.jpegData(compressionQuality: 0.75) else {
                throw OmaAPIError(message: "The selected product photo could not be read.", statusCode: 400)
            }
            guard jpeg.count <= 2 * 1024 * 1024 else {
                throw OmaAPIError(message: "Product photo must be 2 MB or smaller.", statusCode: 413)
            }
            photoData = jpeg
        } catch {
            self.error = error.localizedDescription
        }
    }
}
private struct OmaStockAdjustmentView: View {
    @EnvironmentObject private var store: OmaStore
    @Environment(\.dismiss) private var dismiss
    let product: [String: Any]
    @State private var change = ""
    @State private var reason = ""
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Text(product["name"] as? String ?? "Product")
                Text("Current stock: \(product["stock"] as? Int ?? 0)")
                TextField("Change quantity (+ or -)", text: $change).keyboardType(.numbersAndPunctuation)
                TextField("Reason", text: $reason, axis: .vertical)
                if let error { Text(error).foregroundStyle(.red) }
                Button("Save stock adjustment") {
                    Task {
                        guard let delta = Int(change), delta != 0, !reason.trimmingCharacters(in: .whitespaces).isEmpty,
                              let id = product["id"] as? Int else {
                            error = "Enter a non-zero quantity change and a reason."
                            return
                        }
                        do { try await store.adjustStock(productID: id, change: delta, reason: reason); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }.disabled(!store.writesAllowed)
            }
            .navigationTitle("Adjust stock")
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
        }
    }
}

private struct OmaSalesView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var showNewSale = false
    @State private var selectedSaleID: Int?
    @State private var selectedSaleCanRecord = true
    @State private var ledger: [String: Any]?
    @State private var receiptURL: URL?
    @State private var error: String?
    @State private var searchText = ""

    private var filteredSales: [[String: Any]] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.sales }
        return store.sales.filter { sale in
            let directFields = [
                sale["order_id"] as? String ?? "",
                sale["customer_name"] as? String ?? "",
                sale["customer_phone"] as? String ?? "",
                sale["customer_address"] as? String ?? "",
                sale["customer_city"] as? String ?? "",
                sale["customer_state"] as? String ?? ""
            ]
            let itemMatch = (sale["items"] as? [[String: Any]] ?? []).contains {
                ($0["product_name"] as? String ?? "").localizedCaseInsensitiveContains(query)
            }
            return directFields.contains { $0.localizedCaseInsensitiveContains(query) } || itemMatch
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.red) }
                ForEach(filteredSales.indices, id: \.self) { index in
                    let sale = filteredSales[index]
                    let orderID = sale["order_id"] as? String ?? "Order"
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(orderID).font(.headline)
                            Spacer()
                            Button { UIPasteboard.general.string = orderID } label: {
                                Image(systemName: "doc.on.doc").font(.caption)
                            }
                        }
                        Text(sale["customer_name"] as? String ?? "Customer")
                        HStack {
                            Text("₦\(Int((sale["total_amount"] as? Double) ?? (sale["subtotal_amount"] as? Double ?? 0)))")
                            Spacer()
                            Text(sale["payment_status"] as? String ?? "Pending").foregroundStyle(.secondary)
                        }.font(.caption)
                        if let id = sale["id"] as? Int {
                            HStack {
                                Button("Payment history") {
                                Task {
                                    do {
                                        ledger = try await store.paymentLedger(saleID: id)
                                        selectedSaleCanRecord = (sale["sale_type"] as? String ?? "preorder") == "preorder"
                                        selectedSaleID = id
                                    } catch { self.error = error.localizedDescription }
                                }
                                }.font(.caption)
                                Button("Receipt") {
                                    Task {
                                        do { receiptURL = try await store.receiptPDF(saleID: id) }
                                        catch { self.error = error.localizedDescription }
                                    }
                                }.font(.caption)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Sales")
            .searchable(text: $searchText, prompt: "Customer, phone, order or product")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNewSale = true } label: { Image(systemName: "plus") }
                        .disabled(!store.writesAllowed)
                }
            }
            .refreshable { await store.refresh() }
            .sheet(isPresented: $showNewSale) { OmaNewSaleView() }
            .sheet(isPresented: Binding(get: { receiptURL != nil }, set: { if !$0 { receiptURL = nil } })) {
                if let receiptURL {
                    VStack(spacing: 12) {
                        ShareLink(item: receiptURL) { Label("Share server-generated receipt", systemImage: "square.and.arrow.up") }
                        Button("Print receipt") {
                            let printer = UIPrintInteractionController.shared
                            printer.printingItem = receiptURL
                            printer.present(animated: true, completionHandler: nil)
                        }
                    }.padding()
                }
            }
            .sheet(isPresented: Binding(get: { selectedSaleID != nil }, set: { if !$0 { selectedSaleID = nil; ledger = nil } })) {
                OmaPaymentLedgerView(saleID: selectedSaleID ?? 0, ledger: ledger ?? [:], canRecord: selectedSaleCanRecord)
            }
        }
    }
}

private struct OmaNewSaleView: View {
    @EnvironmentObject private var store: OmaStore
    @Environment(\.dismiss) private var dismiss
    @State private var customer = ""
    @State private var phone = ""
    @State private var state = ""
    @State private var selectedProduct = ""
    @State private var quantity = "1"
    @State private var unitPrice = ""
    @State private var saleType = "preorder"
    @State private var payment = "Paid"
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("Customer") {
                    TextField("Customer name", text: $customer)
                    TextField("Phone number", text: $phone).keyboardType(.phonePad)
                    TextField("State", text: $state)
                }
                Section("Product") {
                    Picker("Product", selection: $selectedProduct) {
                        Text("Choose product").tag("")
                        ForEach(store.products.indices, id: \.self) { index in
                            let product = store.products[index]
                            Text(product["name"] as? String ?? "Product")
                                .tag(String(product["id"] as? Int ?? 0))
                        }
                    }
                    TextField("Quantity", text: $quantity).keyboardType(.numberPad)
                    TextField("Unit price", text: $unitPrice).keyboardType(.decimalPad)
                }
                Section("Payment") {
                    Picker("Sale type", selection: $saleType) {
                        Text("Preorder").tag("preorder")
                        Text("Stock sale").tag("stock")
                    }
                    Picker("Payment status", selection: $payment) {
                        Text("Paid").tag("Paid")
                        Text("Pay Small Small").tag("Pay Small Small")
                    }
                    .disabled(saleType == "stock")
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button(busy ? "Saving…" : "Save sale") {
                    Task {
                        guard let productID = Int(selectedProduct), let qty = Int(quantity), let price = Double(unitPrice) else {
                            error = "Choose a product and enter a valid quantity and price."
                            return
                        }
                        busy = true
                        defer { busy = false }
                        let payload: [String: Any] = [
                            "operation_id": UUID().uuidString,
                            "customer_name": customer,
                            "customer_phone": SharedNativeRules.shared.normalizeNigerianPhone(raw: phone),
                            "customer_address": "",
                            "customer_city": "",
                            "customer_state": state,
                            "notes": "",
                            "payment_status": saleType == "stock" ? "Paid" : payment,
                            "sale_type": saleType,
                            "items": [["product_id": productID, "qty": qty, "unit_price": price]]
                        ]
                        do {
                            let queued = try await store.createSale(payload)
                            store.notice = queued ? "Sale saved securely offline." : "Sale created."
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .disabled(!store.writesAllowed || busy || customer.isEmpty || state.isEmpty || selectedProduct.isEmpty)
            }
            .navigationTitle("New sale")
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } } }
        }
    }
}

private struct OmaPaymentLedgerView: View {
    @EnvironmentObject private var store: OmaStore
    let saleID: Int
    let ledger: [String: Any]
    let canRecord: Bool
    @State private var amount = ""
    @State private var reference = ""
    @State private var sessionID = ""
    @State private var bankChecked = false
    @State private var voidReason = ""
    @State private var error: String?
    @State private var busy = false
    @State private var refreshedLedger: [String: Any] = [:]
    @State private var paymentReceiptURL: URL?
    private var currentLedger: [String: Any] { refreshedLedger.isEmpty ? ledger : refreshedLedger }

    var body: some View {
        NavigationStack {
            List {
                let payments = currentLedger["payments"] as? [[String: Any]] ?? []
                let activeStages = payments.filter { ($0["voided_at"] as? String)?.isEmpty != false }.count
                LabeledContent("Total", value: "₦\(Int((currentLedger["total"] as? Double) ?? 0))")
                LabeledContent("Paid", value: "₦\(Int((currentLedger["amount_paid"] as? Double) ?? 0))")
                LabeledContent("Outstanding", value: "₦\(Int((currentLedger["outstanding"] as? Double) ?? 0))")
                LabeledContent("Minimum first payment", value: "₦\(Int((currentLedger["minimum_first_payment"] as? Double) ?? 0))")
                LabeledContent("Active payment stages", value: "\(activeStages) of 3")
                Section("Verified payments") {
                    if store.isAdmin {
                        TextField("Correction reason (10–500 characters)", text: $voidReason)
                    }
                    ForEach(((currentLedger["payments"] as? [[String: Any]]) ?? []).indices, id: \.self) { index in
                        let payment = (currentLedger["payments"] as? [[String: Any]])?[index] ?? [:]
                        let isVoided = (payment["voided_at"] as? String)?.isEmpty == false
                        VStack(alignment: .leading, spacing: 5) {
                            Text("₦\(Int((payment["amount"] as? Double) ?? 0))").font(.headline)
                            Text(payment["transaction_reference"] as? String ?? "Payment").font(.caption).foregroundStyle(.secondary)
                            Text(payment["session_id"] as? String ?? "No session ID").font(.caption2).foregroundStyle(.secondary)
                            if !isVoided, let paymentID = payment["id"] as? Int {
                                Button("Share payment receipt") {
                                    Task {
                                        do { paymentReceiptURL = try await store.paymentReceiptPNG(saleID: saleID, paymentID: paymentID) }
                                        catch { self.error = error.localizedDescription }
                                    }
                                }.font(.caption)
                            }
                            if store.isAdmin && payment["voided_at"] == nil, let paymentID = payment["id"] as? Int {
                                Button("Void payment") {
                                    Task {
                                        do {
                                            try await store.voidPayment(saleID: saleID, paymentID: paymentID, reason: voidReason)
                                            refreshedLedger = try await store.paymentLedger(saleID: saleID)
                                            error = nil
                                        } catch { self.error = error.localizedDescription }
                                    }
                                }
                                .disabled(!store.writesAllowed || !(10...500).contains(voidReason.trimmingCharacters(in: .whitespacesAndNewlines).count))
                            }
                        }
                    }
                }
                if canRecord {
                    Section("Record bank transfer") {
                    TextField("Amount", text: $amount).keyboardType(.decimalPad)
                    TextField("Transaction reference", text: $reference)
                    TextField("Session ID (optional)", text: $sessionID)
                    Toggle("I have confirmed this transfer against the bank record", isOn: $bankChecked)
                    Button(busy ? "Recording…" : "Record verified payment") {
                        Task {
                            busy = true
                            defer { busy = false }
                            do {
                                try await store.recordPayment(saleID: saleID, amount: amount, reference: reference, sessionID: sessionID)
                                refreshedLedger = try await store.paymentLedger(saleID: saleID)
                                amount = ""; reference = ""; sessionID = ""; bankChecked = false
                                error = nil
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                    .disabled(!store.writesAllowed || busy || !bankChecked || amount.isEmpty || reference.isEmpty)
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Payment ledger")
            .sheet(isPresented: Binding(get: { paymentReceiptURL != nil }, set: { if !$0 { paymentReceiptURL = nil } })) {
                if let paymentReceiptURL {
                    VStack(spacing: 12) {
                        ShareLink(item: paymentReceiptURL) { Label("Share server-generated payment receipt", systemImage: "square.and.arrow.up") }
                        Button("Print payment receipt") {
                            let printer = UIPrintInteractionController.shared
                            printer.printingItem = paymentReceiptURL
                            printer.present(animated: true, completionHandler: nil)
                        }
                    }.padding()
                }
            }
        }
    }
}

private struct OmaShippingView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var error: String?
    @State private var showNewBatch = false
    @State private var showRates = false
    @State private var selectedBatchID: Int?
    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.red) }
                Section("Current rates") {
                    ForEach(store.seaRates.indices, id: \.self) { index in
                        let rate = store.seaRates[index]
                        Text("Sea · ₦\(rate["rate_per_cbm"] as? String ?? String(describing: rate["rate_per_cbm"] ?? "—")) / CBM")
                    }
                    ForEach(store.airRates.indices, id: \.self) { index in
                        let rate = store.airRates[index]
                        let rateType = rate["rate_type"] as? String ?? "normal"
                        let rateLabel = rateType == "express" ? "Express Air" : "Normal & Sensitive Air"
                        Text("\(rateLabel) · ₦\(rate["rate_per_kg"] as? String ?? String(describing: rate["rate_per_kg"] ?? "—")) / kg")
                    }
                    Button("Manage monthly rates") { showRates = true }.disabled(!store.writesAllowed || !store.isAdmin)
                }
                Section("Shipment batches") {
                    ForEach(store.batches.indices, id: \.self) { index in
                        let batch = store.batches[index]
                        VStack(alignment: .leading, spacing: 6) {
                            Text(batch["name"] as? String ?? "Shipment").font(.headline)
                            let mode = batch["transport_mode"] as? String ?? "sea"
                            Text(mode == "air_express" ? "Express Air" : (mode == "air" ? "Normal & Sensitive Air" : "Sea"))
                            Text(batch["status"] as? String ?? "Status").font(.caption).foregroundStyle(.secondary)
                            HStack {
                                if let id = batch["id"] as? Int {
                                    Button("Details") { selectedBatchID = id }
                                    let batchSaleIDs = batch["sale_ids"] as? [Int] ?? []
                                    if (batch["status"] as? String) == "In Transit" {
                                        Button("Mark arrived") {
                                            Task { do { try await store.arriveBatch(id) } catch { self.error = error.localizedDescription } }
                                        }.disabled(!store.writesAllowed || !store.isAdmin)
                                    } else if (batch["status"] as? String) == "Arrived - Awaiting Shipping Payment" {
                                        let canUndo = !batchSaleIDs.isEmpty && batchSaleIDs.allSatisfy { saleID in
                                            guard let sale = store.sales.first(where: { ($0["id"] as? Int) == saleID }) else { return false }
                                            return (sale["shipping_payment_settled"] as? Bool ?? false) == false &&
                                                (sale["delivery_id"] as? Int ?? 0) == 0
                                        }
                                        Button("Undo arrival") {
                                            Task { do { try await store.undoBatchArrival(id); error = nil } catch { self.error = error.localizedDescription } }
                                        }.disabled(!store.writesAllowed || !store.isAdmin || !canUndo)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Shipping")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showNewBatch = true } label: { Image(systemName: "plus") }.disabled(!store.writesAllowed)
                }
            }
            .refreshable { await store.refresh() }
            .sheet(isPresented: $showNewBatch) { OmaNewBatchView() }
            .sheet(isPresented: $showRates) { OmaRatesView() }
            .sheet(isPresented: Binding(get: { selectedBatchID != nil }, set: { if !$0 { selectedBatchID = nil } })) {
                if let selectedBatchID { OmaBatchDetailView(batchID: selectedBatchID) }
            }
            .onChange(of: store.notificationBatchID) { _, newValue in
                guard let newValue else { return }
                selectedBatchID = newValue
                store.notificationBatchID = nil
            }
        }
    }
}

private struct OmaNewBatchView: View {
    @EnvironmentObject private var store: OmaStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var mode = "sea"
    @State private var notes = ""
    @State private var selected = Set<Int>()
    @State private var discounts: [String: String] = [:]
    @State private var error: String?
    @State private var busy = false

    private var availableSales: [[String: Any]] {
        store.sales.filter { sale in
            (sale["sale_type"] as? String ?? "preorder") != "stock" &&
            (sale["order_status"] as? String ?? "") != "Cancelled" &&
            (sale["batch_id"] as? Int ?? 0) == 0 &&
            (sale["delivery_id"] as? Int ?? 0) == 0 &&
            (sale["shipping_payment_settled"] as? Bool ?? false) == false
        }
    }

    private var eligibleItemIDs: [Int] {
        selected.flatMap { saleID in
            let sale = availableSales.first { ($0["id"] as? Int) == saleID }
            let items = sale?["items"] as? [[String: Any]] ?? []
            return items.compactMap { item in
                (item["shared_space_eligible"] as? Bool == true) ? item["id"] as? Int : nil
            }
        }
    }

    private var discountsValid: Bool {
        eligibleItemIDs.allSatisfy { itemID in
            guard let raw = discounts[String(itemID)]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let value = Double(raw), value.isFinite else { return false }
            return value >= 0 && value <= 100
        }
    }

    private var selectedSalesAreAvailable: Bool {
        selected.allSatisfy { saleID in availableSales.contains { ($0["id"] as? Int) == saleID } }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Batch details") {
                    TextField("Batch name", text: $name)
                    Picker("Transport", selection: $mode) {
                        Text("Sea").tag("sea")
                        Text("Normal & Sensitive Air").tag("air")
                        Text("Express Air").tag("air_express")
                    }
                    TextField("Notes (optional)", text: $notes)
                }
                Section("Sales to include") {
                    ForEach(availableSales.indices, id: \.self) { index in
                        let sale = availableSales[index]
                        let id = sale["id"] as? Int ?? 0
                        Toggle(isOn: Binding(get: { selected.contains(id) }, set: { if $0 { selected.insert(id) } else { selected.remove(id) } })) {
                            VStack(alignment: .leading) {
                                Text(sale["order_id"] as? String ?? "Sale #\(id)")
                                Text(sale["customer_name"] as? String ?? "Customer").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Shared-space discount by eligible product line") {
                    ForEach(selected.sorted(), id: \.self) { saleID in
                        if let sale = store.sales.first(where: { ($0["id"] as? Int) == saleID }) {
                            let items = sale["items"] as? [[String: Any]] ?? []
                            ForEach(items.indices, id: \.self) { index in
                                let item = items[index]
                                if item["shared_space_eligible"] as? Bool == true, let itemID = item["id"] as? Int {
                                    TextField("Item #\(itemID) discount %", text: Binding(
                                        get: { discounts[String(itemID)] ?? "" },
                                        set: { discounts[String(itemID)] = $0 }
                                    )).keyboardType(.decimalPad)
                                }
                            }
                        }
                    }
                    Text("Only eligible preorder lines receive the approved discount. The server calculates the actual arrival-month freight.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button(busy ? "Creating…" : "Create locked batch") {
                    Task {
                        busy = true
                        defer { busy = false }
                        let approved = Dictionary(uniqueKeysWithValues: eligibleItemIDs.map { ($0.description, discounts[$0.description] ?? "0") })
                        do {
                            try await store.createBatch(name: name, transportMode: mode, notes: notes, saleIDs: selected.sorted(), discounts: approved)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .disabled(!store.writesAllowed || busy || name.trimmingCharacters(in: .whitespaces).isEmpty || selected.isEmpty || !selectedSalesAreAvailable || !discountsValid)
            }
            .navigationTitle("New shipment batch")
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } } }
        }
    }
}

private struct OmaRatesView: View {
    @EnvironmentObject private var store: OmaStore
    @Environment(\.dismiss) private var dismiss
    @State private var sea = ""
    @State private var normalAir = ""
    @State private var expressAir = ""
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("Sea freight · ₦ per CBM") {
                    TextField("New monthly sea rate", text: $sea).keyboardType(.decimalPad)
                    Button("Save sea rate") {
                        Task { do { try await store.createSeaRate(sea); sea = "" } catch { self.error = error.localizedDescription } }
                    }.disabled(!store.writesAllowed || !store.isAdmin || sea.isEmpty)
                }
                Section("Normal & Sensitive Air · ₦ per kg") {
                    TextField("New monthly rate", text: $normalAir).keyboardType(.decimalPad)
                    Button("Save Normal & Sensitive Air rate") {
                        Task { do { try await store.createAirRate(type: "normal", rate: normalAir); normalAir = "" } catch { self.error = error.localizedDescription } }
                    }.disabled(!store.writesAllowed || !store.isAdmin || normalAir.isEmpty)
                }
                Section("Express Air · ₦ per kg") {
                    TextField("New monthly rate", text: $expressAir).keyboardType(.decimalPad)
                    Button("Save Express Air rate") {
                        Task { do { try await store.createAirRate(type: "express", rate: expressAir); expressAir = "" } catch { self.error = error.localizedDescription } }
                    }.disabled(!store.writesAllowed || !store.isAdmin || expressAir.isEmpty)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Monthly shipping rates")
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } } }
        }
    }
}

private struct OmaBatchDetailView: View {
    @EnvironmentObject private var store: OmaStore
    let batchID: Int
    @State private var batch: [String: Any] = [:]
    @State private var reminders: [[String: Any]] = []
    @State private var notices: [[String: Any]] = []
    @State private var saleDetails: [Int: [String: Any]] = [:]
    @State private var shippingPaymentConfirmed = Set<Int>()
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List {
                Text(batch["status"] as? String ?? "Loading batch…").font(.headline)
                Section("Customers and shipping payments") {
                    ForEach((batch["sale_ids"] as? [Int] ?? []).indices, id: \.self) { index in
                        let saleID = (batch["sale_ids"] as? [Int] ?? [])[index]
                        let sale = saleDetails[saleID] ?? store.sales.first(where: { ($0["id"] as? Int) == saleID }) ?? [:]
                        let hasArrived = (batch["status"] as? String ?? "").localizedCaseInsensitiveContains("arrived")
                        VStack(alignment: .leading) {
                            Text(sale["order_id"] as? String ?? "Sale #\(saleID)")
                            Text(sale["customer_name"] as? String ?? "Customer").font(.caption)
                            if sale["shipping_payment_settled"] as? Bool == true {
                                Text("Shipping payment settled").font(.caption).foregroundStyle(.green)
                            } else if hasArrived {
                                Text("Shipping amount: ₦\(Int((sale["actual_shipping_cost"] as? Double) ?? 0))").font(.caption)
                                Toggle("I confirmed this customer's shipping payment was received", isOn: Binding(
                                    get: { shippingPaymentConfirmed.contains(saleID) },
                                    set: { if $0 { shippingPaymentConfirmed.insert(saleID) } else { shippingPaymentConfirmed.remove(saleID) } }
                                ))
                                Button("Confirm shipping payment") {
                                    Task {
                                        do {
                                            try await store.settleShipping(saleID: saleID)
                                            shippingPaymentConfirmed.remove(saleID)
                                            await load()
                                        } catch { self.error = error.localizedDescription }
                                    }
                                }.disabled(!store.writesAllowed || !shippingPaymentConfirmed.contains(saleID))
                            } else {
                                Text("Shipping payment becomes available after batch arrival.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Shipping reminders") {
                    ForEach(reminders.indices, id: \.self) { index in
                        let message = reminders[index]["message"] as? String ?? "Reminder record"
                        HStack {
                            Text(message)
                            Spacer()
                            ShareLink(item: message) { Image(systemName: "square.and.arrow.up") }
                        }
                    }
                }
                Section("Arrival notices") {
                    ForEach(notices.indices, id: \.self) { index in
                        let message = notices[index]["message"] as? String ?? "Arrival notice"
                        HStack {
                            Text(message)
                            Spacer()
                            ShareLink(item: message) { Image(systemName: "square.and.arrow.up") }
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(batch["name"] as? String ?? "Shipment")
            .task { await load() }
        }
    }

    private func load() async {
        do {
            batch = try await store.batchDetail(batchID)
            reminders = try await store.batchReminders(batchID)
            notices = try await store.batchArrivalNotices(batchID)
            var refreshedSales: [Int: [String: Any]] = [:]
            for saleID in batch["sale_ids"] as? [Int] ?? [] {
                if let detail = try? await store.saleDetail(saleID) { refreshedSales[saleID] = detail }
            }
            saleDetails = refreshedSales
        } catch { self.error = error.localizedDescription }
    }
}

private struct OmaDeliveryView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var error: String?
    @State private var showCreate = false
    @State private var recipient = ""
    @State private var proof = ""
    @State private var courierName = ""
    @State private var courierPhone = ""
    @State private var failureReason = ""
    @State private var historyNote = ""
    @State private var packageWeight = ""
    @State private var packageDimensions = ""
    @State private var labelRemarks = ""
    @State private var deliveryLabelURL: URL?

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.red) }
                Section("Delivery tracking") {
                    if store.deliveries.isEmpty {
                        Text("No delivery records yet.").foregroundStyle(.secondary)
                    }
                    ForEach(store.deliveries.indices, id: \.self) { index in
                        let delivery = store.deliveries[index]
                        let id = delivery["id"] as? Int ?? 0
                        let currentStatus = delivery["status"] as? String ?? "Pending"
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Delivery #\(id)").font(.headline)
                            Text(delivery["delivery_address"] as? String ?? "Customer delivery")
                            Text("\(currentStatus) · \(delivery["method"] as? String ?? "Courier")")
                                .font(.caption).foregroundStyle(.secondary)
                            if let events = delivery["status_history"] as? [[String: Any]], !events.isEmpty {
                                DisclosureGroup("Status history (\(events.count))") {
                                    ForEach(events.indices, id: \.self) { eventIndex in
                                        let event = events[eventIndex]
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("\(event["from_status"] as? String ?? "Created") → \(event["to_status"] as? String ?? "Updated")")
                                                .font(.caption.bold())
                                            Text("\(event["note"] as? String ?? "") · \(event["changed_by"] as? String ?? "") · \(event["changed_at"] as? String ?? "")")
                                                .font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            Group {
                                TextField("Courier name", text: $courierName)
                                TextField("Courier phone", text: $courierPhone).keyboardType(.phonePad)
                                TextField("Recipient name (for delivered)", text: $recipient)
                                TextField("Proof / tracking reference", text: $proof)
                                TextField("Return / failure reason", text: $failureReason, axis: .vertical)
                                TextField("History note (optional)", text: $historyNote, axis: .vertical)
                            }
                            .textInputAutocapitalization(.sentences)
                            if currentStatus != "Pending" {
                                Button("Set status: Pending") { update(id, status: "Pending") }
                                    .disabled(!store.writesAllowed)
                            }
                            if currentStatus != "Out for Delivery" {
                                Button("Set status: Out for Delivery") { update(id, status: "Out for Delivery") }
                                    .disabled(!store.writesAllowed || courierName.trimmingCharacters(in: .whitespaces).isEmpty || courierPhone.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if currentStatus != "Delivered" {
                                Button("Set status: Delivered") { update(id, status: "Delivered") }
                                    .disabled(!store.writesAllowed || recipient.trimmingCharacters(in: .whitespaces).isEmpty || proof.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if currentStatus != "Returned" {
                                Button("Set status: Returned", role: .destructive) { update(id, status: "Returned") }
                                    .disabled(!store.writesAllowed || failureReason.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            Divider()
                            Text("Server-generated delivery label").font(.subheadline.bold())
                            TextField("Package weight (kg)", text: $packageWeight).keyboardType(.decimalPad)
                            TextField("Package dimensions (L × W × H)", text: $packageDimensions)
                            TextField("Label remarks (optional)", text: $labelRemarks, axis: .vertical)
                            Button("Prepare and share delivery label PDF") {
                                Task {
                                    do {
                                        deliveryLabelURL = try await store.prepareDeliveryLabel(
                                            id, weightKg: packageWeight, dimensions: packageDimensions, remarks: labelRemarks
                                        )
                                        error = nil
                                    } catch { self.error = error.localizedDescription }
                                }
                            }
                            .disabled(!store.writesAllowed || (Double(packageWeight) ?? 0) <= 0 || packageDimensions.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .navigationTitle("Delivery")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showCreate = true } label: { Image(systemName: "plus") }.disabled(!store.writesAllowed) } }
            .refreshable { await store.refresh() }
            .sheet(isPresented: $showCreate) { OmaNewDeliveryView() }
            .sheet(isPresented: Binding(get: { deliveryLabelURL != nil }, set: { if !$0 { deliveryLabelURL = nil } })) {
                if let deliveryLabelURL {
                    VStack(spacing: 14) {
                        ShareLink(item: deliveryLabelURL) {
                            Label("Share server-generated delivery label", systemImage: "square.and.arrow.up")
                        }
                        Button("Print delivery label") {
                            let printer = UIPrintInteractionController.shared
                            printer.printingItem = deliveryLabelURL
                            printer.present(animated: true, completionHandler: nil)
                        }
                    }.padding()
                }
            }
        }
    }

    private func update(_ id: Int, status: String) {
        Task {
            do {
                try await store.updateDelivery(
                    id, status: status, courierName: courierName, courierPhone: courierPhone,
                    recipientName: recipient, proofReference: proof, failureReason: failureReason,
                    historyNote: historyNote
                )
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}

enum OmaDeliveryConsolidationRules {
    static func sameBatch(_ batchIDs: [Int?]) -> Bool {
        guard batchIDs.count > 1 else { return true }
        guard let first = batchIDs.first ?? nil, first > 0 else { return false }
        return batchIDs.allSatisfy { $0 == first }
    }

    static func sameCustomerAttribute(
        phones: [String],
        names: [String],
        cities: [String],
        states: [String]
    ) -> Bool {
        guard phones.count > 1 else { return true }
        let attributes = [
            phones.map { SharedNativeRules.shared.normalizeNigerianPhone(raw: $0) },
            names.map(normalizedText),
            cities.map(normalizedText),
            states.map(normalizedText)
        ]
        return attributes.contains { values in
            guard let first = values.first, !first.isEmpty else { return false }
            return Set(values).count == 1
        }
    }

    private static func normalizedText(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

private struct OmaNewDeliveryView: View {
    @EnvironmentObject private var store: OmaStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<Int>()
    @State private var method = "Courier"
    @State private var address = ""
    @State private var notes = ""
    @State private var courierName = ""
    @State private var courierPhone = ""
    @State private var error: String?
    @State private var busy = false

    private var selectedSales: [[String: Any]] {
        store.readyDeliveries.filter { selected.contains($0["id"] as? Int ?? -1) }
    }

    private var sameBatch: Bool {
        OmaDeliveryConsolidationRules.sameBatch(selectedSales.map { $0["batch_id"] as? Int })
    }

    private var sameCustomerAttribute: Bool {
        OmaDeliveryConsolidationRules.sameCustomerAttribute(
            phones: selectedSales.map { $0["customer_phone"] as? String ?? "" },
            names: selectedSales.map { $0["customer_name"] as? String ?? "" },
            cities: selectedSales.map { $0["customer_city"] as? String ?? "" },
            states: selectedSales.map { $0["customer_state"] as? String ?? "" }
        )
    }

    private var canCreate: Bool {
        selectedSales.count == selected.count && !selectedSales.isEmpty && (selectedSales.count < 2 || (sameBatch && sameCustomerAttribute))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Eligible sales") {
                    ForEach(store.readyDeliveries.indices, id: \.self) { index in
                        let sale = store.readyDeliveries[index]
                        let id = sale["id"] as? Int ?? 0
                        Toggle(isOn: Binding(get: { selected.contains(id) }, set: { if $0 { selected.insert(id) } else { selected.remove(id) } })) {
                            VStack(alignment: .leading) {
                                Text(sale["order_id"] as? String ?? "Sale #\(id)")
                                Text(sale["customer_name"] as? String ?? "Customer").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if selectedSales.count > 1 && !sameBatch {
                        Text("Consolidated deliveries must contain sales from one shipment batch.").font(.caption).foregroundStyle(.red)
                    } else if selectedSales.count > 1 && !sameCustomerAttribute {
                        Text("Selected sales do not share a normalized phone, name, city or state. Create separate deliveries.").font(.caption).foregroundStyle(.red)
                    }
                    Text("Only explicitly selected sales are consolidated. The server enforces same-batch and customer-match rules.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !store.deliverySuggestions.isEmpty {
                    Section("Consolidation suggestions") {
                        ForEach(store.deliverySuggestions.indices, id: \.self) { index in
                            let suggestion = store.deliverySuggestions[index]
                            let saleIDs = suggestion["sale_ids"] as? [Int] ?? []
                            Button {
                                selected = Set(saleIDs)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(suggestion["label"] as? String ?? "Suggested group")
                                    Text("\(suggestion["value"] as? String ?? "") · \(saleIDs.count) sales · same batch")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .disabled(saleIDs.count < 2 || saleIDs.contains(where: { id in
                                !(store.readyDeliveries.contains { ($0["id"] as? Int) == id })
                            }))
                        }
                    }
                }
                Section("Delivery details") {
                    Picker("Method", selection: $method) {
                        Text("Courier").tag("Courier")
                        Text("Self Pickup").tag("Self Pickup")
                        Text("Interstate").tag("Interstate")
                    }
                    TextField("Delivery address", text: $address, axis: .vertical)
                    TextField("Courier name (optional)", text: $courierName)
                    TextField("Courier phone (optional)", text: $courierPhone).keyboardType(.phonePad)
                    TextField("Notes (optional)", text: $notes)
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button(busy ? "Creating…" : "Create delivery") {
                    Task {
                        busy = true
                        defer { busy = false }
                        do {
                            try await store.createDelivery(saleIDs: selected.sorted(), method: method, address: address, notes: notes, courierName: courierName, courierPhone: courierPhone)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .disabled(!store.writesAllowed || busy || !canCreate || (selectedSales.count > 1 && address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            .navigationTitle("New delivery")
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } } }
        }
    }
}

private struct OmaChatView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var draft = ""
    @State private var error: String?
    @State private var photoSelection: PhotosPickerItem?
    @State private var audioRecorder: AVAudioRecorder?
    @State private var audioURL: URL?
    @State private var recording = false
    @State private var replyTo: [String: Any]?
    var body: some View {
        NavigationStack {
            VStack {
                List {
                    if store.messages.count >= 100 {
                        Button("Load older messages") { Task { await store.loadOlderChatMessages() } }
                    }
                    ForEach(store.messages.indices, id: \.self) { index in
                        OmaChatMessageRow(message: store.messages[index]) {
                            replyTo = store.messages[index]
                        }
                    }
                }
                if let replyTo {
                    HStack {
                        Text("Replying to \(replyTo["sender_username"] as? String ?? "team member")").font(.caption)
                        Spacer()
                        Button("Cancel") { self.replyTo = nil }.font(.caption)
                    }.padding(.horizontal)
                }
                HStack {
                    PhotosPicker(selection: $photoSelection, matching: .images) {
                        Image(systemName: "photo").font(.title3)
                    }
                    .disabled(!store.writesAllowed)
                    Button(recording ? "Stop" : "Voice") {
                        if recording {
                            audioRecorder?.stop()
                            audioRecorder = nil
                            recording = false
                            if let audioURL {
                                Task {
                                    do {
                                        let data = try Data(contentsOf: audioURL)
                                        guard data.count <= 8 * 1024 * 1024 else { throw OmaAPIError(message: "Voice note exceeds the 8 MB upload limit.", statusCode: 413) }
                                        try await store.sendChat(draft, audio: data, filename: "voice-note.m4a", mimeType: "audio/mp4", replyToID: replyTo?["id"] as? Int)
                                        draft = ""
                                        replyTo = nil
                                        try? FileManager.default.removeItem(at: audioURL)
                                    } catch { self.error = error.localizedDescription }
                                }
                            }
                        } else {
                            do {
                                let session = AVAudioSession.sharedInstance()
                                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                                try session.setActive(true)
                                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
                                let settings: [String: Any] = [
                                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                                    AVSampleRateKey: 44100,
                                    AVNumberOfChannelsKey: 1,
                                    AVEncoderBitRateKey: 96000
                                ]
                                let recorder = try AVAudioRecorder(url: url, settings: settings)
                                recorder.record()
                                audioURL = url
                                audioRecorder = recorder
                                recording = true
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                    .disabled(!store.writesAllowed)
                    TextField("Message the team or @Annie", text: $draft, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    Button("Send") {
                        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !value.isEmpty else { return }
                        Task {
                            do { try await store.sendChat(value, replyToID: replyTo?["id"] as? Int); draft = ""; replyTo = nil; error = nil }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                    .disabled(!store.writesAllowed || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.padding()
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
                if let chatError = store.error { Text(chatError).foregroundStyle(.red).font(.caption) }
            }
            .navigationTitle("Team chat")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Refresh") { Task { await store.refreshChat() } } } }
            .task {
                await store.refreshChat()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { await store.refreshChat() }
                }
            }
            .onChange(of: store.notificationChatMessageID) { _, newValue in
                guard newValue != nil else { return }
                Task { await store.refreshChat() }
                store.notificationChatMessageID = nil
            }
            .onChange(of: photoSelection) { _, selection in
                guard let selection else { return }
                Task {
                    do {
                        guard let data = try await selection.loadTransferable(type: Data.self) else { return }
                        guard data.count <= 12 * 1024 * 1024 else { throw OmaAPIError(message: "Photo exceeds the 12 MB upload limit.", statusCode: 413) }
                        try await store.sendChat(draft, photo: data, filename: "chat-photo.jpg", replyToID: replyTo?["id"] as? Int)
                        draft = ""
                        replyTo = nil
                        photoSelection = nil
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
    }
}

private struct OmaChatMessageRow: View {
    @EnvironmentObject private var store: OmaStore
    let message: [String: Any]
    let onReply: () -> Void
    @State private var photoData: Data?
    @State private var audioPlayer: AVPlayer?
    @State private var error: String?
    @State private var showEdit = false
    @State private var showDelete = false
    @State private var editedContent = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(message["sender_username"] as? String ?? "Team member").font(.caption.bold())
            Text(message["content"] as? String ?? "")
            if let reactions = message["reactions"] as? [String: Int], !reactions.isEmpty {
                HStack(spacing: 6) {
                    ForEach(reactions.keys.sorted(), id: \.self) { emoji in
                        Button("\(emoji) \(reactions[emoji] ?? 0)") {
                            guard let id = message["id"] as? Int else { return }
                            let mine = (message["my_reactions"] as? [String] ?? []).contains(emoji)
                            Task { do { try await store.reactChatMessage(id, emoji: emoji, add: !mine) } catch { self.error = error.localizedDescription } }
                        }.font(.caption2)
                    }
                }
            }
            if message["attachment_url"] as? String != nil, let id = message["id"] as? Int {
                Button("Load photo") {
                    Task {
                        do { photoData = try await store.chatAttachmentData(messageID: id) }
                        catch { self.error = error.localizedDescription }
                    }
                }.font(.caption)
                if let photoData, let image = UIImage(data: photoData) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220)
                }
            }
            if message["has_audio"] as? Bool == true, let id = message["id"] as? Int {
                Button("Play voice note") {
                    Task {
                        do {
                            let url = try await store.chatAudioURL(messageID: id)
                            audioPlayer = AVPlayer(url: url)
                            audioPlayer?.play()
                        } catch { self.error = error.localizedDescription }
                    }
                }.font(.caption)
            }
            if let error { Text(error).foregroundStyle(.red).font(.caption2) }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("Reply", systemImage: "arrowshape.turn.up.left", action: onReply)
            if store.writesAllowed {
                Button("👍") { toggleReaction("👍") }
                Button("❤️") { toggleReaction("❤️") }
                Button("😂") { toggleReaction("😂") }
                if (message["sender_user_id"] as? Int) == (store.user?["id"] as? Int) {
                    Button("Edit", systemImage: "pencil") {
                        editedContent = message["content"] as? String ?? ""
                        showEdit = true
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { showDelete = true }
                }
            }
        }
        .alert("Edit message", isPresented: $showEdit) {
            TextField("Message", text: $editedContent)
            Button("Cancel", role: .cancel) { }
            Button("Save") {
                guard let id = message["id"] as? Int else { return }
                Task { do { try await store.updateChatMessage(id, content: editedContent) } catch { self.error = error.localizedDescription } }
            }
        }
        .confirmationDialog("Delete this message?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Delete message", role: .destructive) {
                guard let id = message["id"] as? Int else { return }
                Task { do { try await store.deleteChatMessage(id) } catch { self.error = error.localizedDescription } }
            }
            Button("Cancel", role: .cancel) { }
        }
    }

    private func toggleReaction(_ emoji: String) {
        guard let id = message["id"] as? Int else { return }
        let mine = (message["my_reactions"] as? [String] ?? []).contains(emoji)
        Task { do { try await store.reactChatMessage(id, emoji: emoji, add: !mine) } catch { self.error = error.localizedDescription } }
    }
}

private struct OmaMoreView: View {
    @EnvironmentObject private var store: OmaStore
    var body: some View {
        NavigationStack {
            List {
                Section("Account") {
                    LabeledContent("Signed in as", value: store.username)
                    LabeledContent("Role", value: store.isAdmin ? "Administrator" : "Staff")
                    NavigationLink("Profile and password") { OmaProfileView() }
                }
                Section("Business workspace") {
                    NavigationLink("Reports") { OmaReportsView() }
                    NavigationLink("Stock history") { OmaStockHistoryView() }
                    NavigationLink("Offline sales queue (\(store.offlineQueue.count))") { OmaOfflineQueueView() }
                    if store.isAdmin {
                        NavigationLink("Team and staff") { OmaStaffView() }
                        NavigationLink("Audit log") { OmaAuditView() }
                        NavigationLink("Business settings") { OmaSettingsView() }
                        NavigationLink("Notification diagnostics") { OmaNotificationDiagnosticsView() }
                    }
                }
                Section("App status") {
                    LabeledContent("Shared rules", value: SharedNativeRules.shared.versionLabel())
                    LabeledContent("Production writes", value: store.writesAllowed ? "Enabled for staging" : "Disabled")
                    LabeledContent("Connection", value: store.offlineMode ? "Offline cache" : "Online")
                    LabeledContent("Cached change events", value: String(store.cachedChangeCount))
                    LabeledContent("Pending offline sales", value: String(store.queuedSaleCount))
                    LabeledContent("Offline conflicts", value: String(store.conflictedSaleCount))
                    if let notice = store.notice { Text(notice).foregroundStyle(.green) }
                    if let error = store.error { Text(error).foregroundStyle(.red) }
                    Button("Refresh business data") { Task { await store.refresh() } }
                    Button("Sign out", role: .destructive) { Task { await store.logout() } }
                }
            }
            .navigationTitle("More")
        }
    }
}

private struct OmaOfflineQueueView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var discardID: String?
    @State private var showDiscard = false
    var body: some View {
        List {
            if store.offlineQueue.isEmpty {
                ContentUnavailableView("No queued sales", systemImage: "checkmark.circle", description: Text("Offline sales will appear here until the server confirms them."))
            }
            ForEach(store.offlineQueue.indices, id: \.self) { index in
                let entry = store.offlineQueue[index]
                let operationID = entry["operation_id"] as? String ?? ""
                let payload = entry["payload"] as? [String: Any] ?? [:]
                let canRetry = (entry["owner_user_id"] as? Int) == (store.user?["id"] as? Int)
                VStack(alignment: .leading, spacing: 5) {
                    if canRetry {
                        Text(payload["customer_name"] as? String ?? "Offline sale").font(.headline)
                        Text("Order: \(payload["order_id"] as? String ?? operationID)")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("Status: \((entry["status"] as? String ?? "pending").capitalized)")
                            .font(.caption)
                        if let error = entry["error"] as? String, !error.isEmpty {
                            Text(error).font(.caption).foregroundStyle(.red)
                        }
                    } else {
                        Text("Saved sale from another staff account").font(.headline)
                        Text("Its customer and order details are hidden while you are signed in to a different account.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        if canRetry {
                            Button("Retry") { Task { await store.retryQueuedSale(operationID) } }
                        } else {
                            Text("Sign in as the original staff account to sync").font(.caption2).foregroundStyle(.secondary)
                        }
                        Button("Discard", role: .destructive) {
                            discardID = operationID
                            showDiscard = true
                        }
                    }
                }
            }
        }
        .navigationTitle("Offline sales queue")
        .confirmationDialog("Discard this offline sale?", isPresented: $showDiscard, titleVisibility: .visible) {
            Button("Discard permanently", role: .destructive) {
                if let discardID { store.discardQueuedSale(discardID) }
                discardID = nil
            }
            Button("Cancel", role: .cancel) { discardID = nil }
        } message: {
            Text("This removes the saved sale from this device. It cannot be recovered from the server.")
        }
    }
}

private struct OmaProfileView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var username = ""
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var photoSelection: PhotosPickerItem?
    @State private var error: String?
    @State private var notice: String?

    var body: some View {
        Form {
            Section("Profile") {
                TextField("Username", text: $username)
                PhotosPicker(selection: $photoSelection, matching: .images) {
                    Label("Change profile photo", systemImage: "person.crop.circle")
                }
                Button("Save profile") {
                    Task {
                        do {
                            try await store.updateProfile(username: username)
                            notice = "Profile updated."
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(!store.writesAllowed || username.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Section("Change password") {
                SecureField("Current password", text: $currentPassword)
                SecureField("New password (8+ characters)", text: $newPassword)
                SecureField("Confirm new password", text: $confirmPassword)
                Button("Change password") {
                    Task {
                        guard newPassword.count >= 8 else { error = "New password must contain at least 8 characters."; return }
                        guard newPassword == confirmPassword else { error = "The new passwords do not match."; return }
                        do {
                            try await store.changePassword(current: currentPassword, next: newPassword)
                            currentPassword = ""; newPassword = ""; confirmPassword = ""
                            notice = "Password changed. Your current session was refreshed."
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(!store.writesAllowed || currentPassword.isEmpty || newPassword.isEmpty || confirmPassword.isEmpty)
            }
            if let notice { Text(notice).foregroundStyle(.green) }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Profile")
        .task { username = store.profile["username"] as? String ?? store.username }
        .onChange(of: photoSelection) { _, selection in
            guard let selection else { return }
            Task {
                do {
                    guard let data = try await selection.loadTransferable(type: Data.self),
                          let image = UIImage(data: data),
                          let jpeg = image.jpegData(compressionQuality: 0.72) else {
                        throw OmaAPIError(message: "The selected photo could not be read.", statusCode: 400)
                    }
                    guard jpeg.count <= 4 * 1024 * 1024 else { throw OmaAPIError(message: "Profile photo exceeds the 4 MB upload limit.", statusCode: 413) }
                    try await store.updateProfile(username: username, photoBase64: jpeg.base64EncodedString())
                    notice = "Profile photo updated."
                    photoSelection = nil
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}

private struct OmaStaffView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var showCreate = false
    @State private var error: String?
    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            ForEach(store.users.indices, id: \.self) { index in
                let staff = store.users[index]
                let id = staff["id"] as? Int ?? 0
                let isPrimary = staff["is_primary_admin"] as? Bool ?? false
                let isSelf = id == (store.user?["id"] as? Int ?? -1)
                VStack(alignment: .leading, spacing: 5) {
                    Text(staff["username"] as? String ?? "Staff").font(.headline)
                    Text("\((staff["role"] as? String ?? "staff").capitalized) · \((staff["is_active"] as? Bool ?? false) ? "Active" : "Inactive")")
                        .font(.caption).foregroundStyle(.secondary)
                    if !isPrimary && !isSelf {
                        Menu("Manage account") {
                            Button("Make administrator") { update(id, ["role": "admin"]) }
                            Button("Set as staff") { update(id, ["role": "staff"]) }
                            Button((staff["is_active"] as? Bool ?? false) ? "Deactivate" : "Activate") {
                                update(id, ["is_active": !(staff["is_active"] as? Bool ?? false)])
                            }
                            Button("Delete user", role: .destructive) {
                                Task { do { try await store.deleteUser(id) } catch { self.error = error.localizedDescription } }
                            }
                        }
                    } else if isSelf {
                        Text("Your own role cannot be changed here.").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text("Primary administrator account").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Team and staff")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showCreate = true } label: { Image(systemName: "plus") }.disabled(!store.writesAllowed) } }
        .sheet(isPresented: $showCreate) { OmaNewStaffView() }
        .refreshable { await store.refresh() }
    }

    private func update(_ id: Int, _ values: [String: Any]) {
        Task {
            do { try await store.updateUser(id, values: values) }
            catch { self.error = error.localizedDescription }
        }
    }
}

private struct OmaNewStaffView: View {
    @EnvironmentObject private var store: OmaStore
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var role = "staff"
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                TextField("Username", text: $username)
                SecureField("Temporary password (8+ characters)", text: $password)
                Picker("Role", selection: $role) {
                    Text("Staff").tag("staff")
                    Text("Administrator").tag("admin")
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button(busy ? "Creating…" : "Create account") {
                    Task {
                        busy = true
                        defer { busy = false }
                        do {
                            try await store.createUser(username: username, password: password, role: role)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .disabled(!store.writesAllowed || busy || username.trimmingCharacters(in: .whitespaces).isEmpty || password.count < 8)
            }
            .navigationTitle("New staff account")
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
        }
    }
}

private struct OmaAuditView: View {
    @EnvironmentObject private var store: OmaStore
    var body: some View {
        List(store.auditEvents.indices, id: \.self) { index in
            let item = store.auditEvents[index]
            VStack(alignment: .leading, spacing: 4) {
                Text(item["action"] as? String ?? "Audit event").font(.headline)
                Text("\(item["username"] as? String ?? "User") · \(item["target_type"] as? String ?? "Record") #\(item["target_id"] as? Int ?? 0)")
                    .font(.caption).foregroundStyle(.secondary)
                Text(item["created_at"] as? String ?? "").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Audit log")
        .refreshable { await store.refresh() }
    }
}

private struct OmaReportsView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var startDate = Calendar.current.date(byAdding: .day, value: -29, to: Date()) ?? Date()
    @State private var endDate = Date()
    @State private var salesReport: [String: Any] = [:]
    @State private var shippingRows: [[String: Any]] = []
    @State private var inventoryRows: [[String: Any]] = []
    @State private var csvURL: URL?
    @State private var error: String?

    var body: some View {
        Form {
            Section("Reporting period") {
                DatePicker("From", selection: $startDate, displayedComponents: .date)
                DatePicker("To", selection: $endDate, displayedComponents: .date)
                Button("Generate reports") {
                    Task {
                        do {
                            let formatter = DateFormatter()
                            formatter.locale = Locale(identifier: "en_US_POSIX")
                            formatter.dateFormat = "yyyy-MM-dd"
                            salesReport = try await store.salesReport(startDate: formatter.string(from: startDate), endDate: formatter.string(from: endDate))
                            shippingRows = try await store.shippingReport()
                            inventoryRows = try await store.inventoryReport()
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }
            if let totals = salesReport["totals"] as? [String: Any] {
                Section("Sales summary") {
                    LabeledContent("Sales total", value: money(totals["total"]))
                    LabeledContent("Subtotal", value: money(totals["subtotal"]))
                    LabeledContent("Estimated shipping", value: money(totals["estimated_shipping"]))
                    LabeledContent("Actual shipping", value: money(totals["actual_shipping"]))
                    LabeledContent("Sales records", value: String((salesReport["sales"] as? [[String: Any]])?.count ?? 0))
                    Button("Export sales CSV") { exportSalesCSV() }
                }
            }
            Section("Other report totals") {
                LabeledContent("Shipping records", value: String(shippingRows.count))
                LabeledContent("Inventory products", value: String(inventoryRows.count))
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Reports")
        .sheet(isPresented: Binding(get: { csvURL != nil }, set: { if !$0 { csvURL = nil } })) {
            if let csvURL {
                ShareLink(item: csvURL) { Label("Share sales CSV", systemImage: "square.and.arrow.up") }.padding()
            }
        }
    }

    private func exportSalesCSV() {
        let rows = salesReport["sales"] as? [[String: Any]] ?? []
        let header = ["Order ID", "Customer", "Phone", "Sale date", "Total", "Paid", "Balance", "Payment status"]
        let lines = rows.map { row in
            [
                row["order_id"] as? String ?? "",
                row["customer_name"] as? String ?? "",
                row["customer_phone"] as? String ?? "",
                row["sale_date"] as? String ?? "",
                String(describing: row["total_amount"] ?? ""),
                String(describing: row["amount_paid"] ?? ""),
                String(describing: row["balance"] ?? ""),
                row["payment_status"] as? String ?? ""
            ].map(csvEscape).joined(separator: ",")
        }
        let csv = ([header.map(csvEscape).joined(separator: ",")] + lines).joined(separator: "\n")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("OmaSales-Sales-Report.csv")
        do {
            try Data(csv.utf8).write(to: url, options: .atomic)
            csvURL = url
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func csvEscape(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private func money(_ value: Any?) -> String {
        let number = (value as? NSNumber)?.doubleValue ?? 0
        return "₦" + NumberFormatter.localizedString(from: NSNumber(value: number), number: .decimal)
    }
}

private struct OmaSettingsView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var businessName = ""
    @State private var businessPhone = ""
    @State private var address = ""
    @State private var bankName = ""
    @State private var accountNumber = ""
    @State private var accountName = ""
    @State private var instagram = ""
    @State private var error: String?
    @State private var notice: String?
    var body: some View {
        Form {
            Section("Business") {
                TextField("Business name", text: $businessName)
                TextField("Business phone", text: $businessPhone)
                TextField("Business address", text: $address, axis: .vertical)
                TextField("Instagram handle", text: $instagram)
            }
            Section("Bank details") {
                TextField("Bank name", text: $bankName)
                TextField("Account number", text: $accountNumber).keyboardType(.numberPad)
                TextField("Account name", text: $accountName)
            }
            Button("Save business settings") {
                Task {
                    do {
                        try await store.updateSettings([
                            "business_name": businessName,
                            "business_phone": businessPhone,
                            "business_address": address,
                            "instagram_handle": instagram,
                            "bank_name": bankName,
                            "bank_account_number": accountNumber,
                            "bank_account_name": accountName
                        ])
                        notice = "Settings saved."
                        error = nil
                    } catch { self.error = error.localizedDescription }
                }
            }.disabled(!store.writesAllowed)
            if let notice { Text(notice).foregroundStyle(.green) }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Business settings")
        .task {
            businessName = store.settings["business_name"] as? String ?? ""
            businessPhone = store.settings["business_phone"] as? String ?? ""
            address = store.settings["business_address"] as? String ?? ""
            instagram = store.settings["instagram_handle"] as? String ?? ""
            bankName = store.settings["bank_name"] as? String ?? ""
            accountNumber = store.settings["bank_account_number"] as? String ?? ""
            accountName = store.settings["bank_account_name"] as? String ?? ""
        }
    }
}

private struct OmaStockHistoryView: View {
    @EnvironmentObject private var store: OmaStore
    var body: some View {
        List(store.stockEvents.indices, id: \.self) { index in
            let item = store.stockEvents[index]
            VStack(alignment: .leading, spacing: 4) {
                Text(item["product_name"] as? String ?? "Stock adjustment").font(.headline)
                Text("\(item["change_qty"] as? Int ?? 0) · \(item["reason"] as? String ?? "No reason")")
                    .font(.caption).foregroundStyle(.secondary)
                Text(item["created_at"] as? String ?? "").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Stock history")
        .refreshable { await store.refresh() }
    }
}

private struct OmaNotificationDiagnosticsView: View {
    @EnvironmentObject private var store: OmaStore
    @State private var diagnostics: [String: Any] = [:]
    @State private var error: String?
    var body: some View {
        List {
            ForEach(diagnostics.keys.sorted(), id: \.self) { key in
                LabeledContent(key, value: String(describing: diagnostics[key] ?? ""))
            }
            if let error { Text(error).foregroundStyle(.red) }
            Button("Refresh diagnostics") {
                Task {
                    do { diagnostics = try await store.notificationDiagnostic(); error = nil }
                    catch { self.error = error.localizedDescription }
                }
            }
        }
        .navigationTitle("Notification diagnostics")
        .task {
            do { diagnostics = try await store.notificationDiagnostic() }
            catch { self.error = error.localizedDescription }
        }
    }
}

