import Foundation

struct ApiError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

/// Client for server/kindkeys_server.py.
struct Api {
    let base: String

    init(_ base: String) {
        self.base = Api.normalize(base)
    }

    static func normalize(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.isEmpty && !s.hasPrefix("http://") && !s.hasPrefix("https://") { s = "http://" + s }
        return s
    }

    @discardableResult
    func call(_ method: String, _ path: String, token: String? = nil, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard !base.isEmpty, let url = URL(string: base + path) else {
            throw ApiError(status: 0, message: "No server address set")
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw ApiError(status: 0, message: "Can't reach the KindKeys server at \(base). Check the address, that the server is running, and that this iPhone is on the same Wi-Fi.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
        guard (200..<300).contains(status) else {
            throw ApiError(status: status, message: json["error"] as? String ?? "Server error \(status)")
        }
        return json
    }

    // Parent
    func createFamily() async throws -> [String: Any] { try await call("POST", "/api/families") }
    func family(key: String) async throws -> [String: Any] { try await call("GET", "/api/family", token: key) }
    func newPairingCode(key: String) async throws -> [String: Any] { try await call("POST", "/api/family/pairing-code", token: key) }
    func alerts(key: String, after: Int = 0) async throws -> [[String: Any]] {
        try await call("GET", "/api/alerts?after=\(after)&limit=200", token: key)["alerts"] as? [[String: Any]] ?? []
    }
    func deleteAlert(key: String, id: Int) async throws { try await call("DELETE", "/api/alerts/\(id)", token: key) }
    func unlinkDevice(key: String, id: String) async throws { try await call("DELETE", "/api/devices/\(id)", token: key) }

    // Child
    func pair(code: String, name: String) async throws -> [String: Any] {
        try await call("POST", "/api/pair", body: ["code": code, "device_name": name, "platform": "ios"])
    }
    func postAlert(token: String, alert: [String: Any]) async throws -> [String: Any] {
        try await call("POST", "/api/alerts", token: token, body: alert)
    }
    func heartbeat(token: String, status: [String: Any]) async throws {
        try await call("POST", "/api/heartbeat", token: token, body: ["status": status])
    }
}
