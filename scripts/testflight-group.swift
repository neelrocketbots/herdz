// Usage: swift scripts/testflight-group.swift <bundle-id> <build-number> <tester-group-name>
// Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (App Store Connect API key .p8).
// Waits for the uploaded build to finish processing, then adds it to the named TestFlight group.
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 4 else { fail("usage: testflight-group.swift <bundle-id> <build-number> <group-name>") }
let (bundleID, buildNumber, groupName) = (args[1], args[2], args[3])
let env = ProcessInfo.processInfo.environment
guard let keyID = env["ASC_KEY_ID"], let issuer = env["ASC_ISSUER_ID"], let keyPath = env["ASC_KEY_PATH"],
      let pem = try? String(contentsOfFile: keyPath, encoding: .utf8),
      let key = try? P256.Signing.PrivateKey(pemRepresentation: pem)
else { fail("ASC_KEY_ID, ASC_ISSUER_ID and a readable ASC_KEY_PATH are required") }

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func b64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

/// A fresh 15-minute token per request, so long processing waits never outlive it.
func token() throws -> String {
    let now = Int(Date().timeIntervalSince1970)
    let header = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID, "typ": "JWT"])
    let claims = try JSONSerialization.data(withJSONObject: [
        "iss": issuer, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1",
    ] as [String: Any])
    let input = b64url(header) + "." + b64url(claims)
    let signature = try key.signature(for: Data(input.utf8)).rawRepresentation
    return input + "." + b64url(signature)
}

func request(_ method: String, _ path: String, query: [String: String] = [:], body: Any? = nil) async throws -> [String: Any] {
    var components = URLComponents(string: "https://api.appstoreconnect.apple.com" + path)!
    if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
    var req = URLRequest(url: components.url!)
    req.httpMethod = method
    req.setValue("Bearer \(try token())", forHTTPHeaderField: "Authorization")
    if let body {
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, response) = try await URLSession.shared.data(for: req)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
        fail("\(method) \(path) -> HTTP \(status): \(String(decoding: data, as: UTF8.self))")
    }
    if data.isEmpty { return [:] }
    return (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

func items(_ json: [String: Any]) -> [[String: Any]] { json["data"] as? [[String: Any]] ?? [] }

let apps = items(try await request("GET", "/v1/apps", query: ["filter[bundleId]": bundleID]))
guard let appID = apps.first?["id"] as? String else { fail("No App Store Connect app for \(bundleID)") }

let groups = items(try await request("GET", "/v1/betaGroups", query: ["filter[app]": appID, "filter[name]": groupName]))
guard let groupID = groups.first?["id"] as? String else { fail("No TestFlight group named \"\(groupName)\"") }

// Processing usually takes 5-20 minutes; give it up to an hour.
var buildID: String?
for attempt in 1...120 {
    let builds = items(try await request("GET", "/v1/builds", query: [
        "filter[app]": appID, "filter[version]": buildNumber, "limit": "1",
    ]))
    if let build = builds.first, let attrs = build["attributes"] as? [String: Any] {
        let state = attrs["processingState"] as? String ?? "?"
        print("build \(buildNumber): \(state) (check \(attempt))")
        if state == "VALID" { buildID = build["id"] as? String; break }
        if state == "FAILED" || state == "INVALID" { fail("Build \(buildNumber) processing ended as \(state)") }
    } else {
        print("build \(buildNumber): not visible yet (check \(attempt))")
    }
    try await Task.sleep(for: .seconds(30))
}
guard let buildID else { fail("Build \(buildNumber) did not finish processing within an hour") }

_ = try await request("POST", "/v1/betaGroups/\(groupID)/relationships/builds",
                      body: ["data": [["type": "builds", "id": buildID]]])
print("Added build \(buildNumber) to TestFlight group \"\(groupName)\"")
