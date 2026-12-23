import ActivityKit
import AppIntents
import Foundation
import Security


@available(iOS 16.2, *)
struct DSHLiveAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var kind: String
    var mood: String
    var title: String
    var text: String
    var chip: String
    var since: Date?
    var until: Date?
    var host: String
    var session: String
    var event: String?
    var requestId: String?
    var badgeCount: Int
    var art: String?
    var pixelArt: Bool
    var tint: UInt32
    var tintDark: UInt32
    var canStop: Bool
    var stopLabel: String
    var staleLabel: String
    var approveLabel: String
    var declineLabel: String

    enum CodingKeys: String, CodingKey {
      case kind, mood, title, text, chip, since, until, host, session, event
      case requestId, badgeCount, art, pixelArt, tint, tintDark, canStop
      case stopLabel, staleLabel, approveLabel, declineLabel
    }

    init(
      kind: String,
      mood: String,
      title: String,
      text: String,
      chip: String,
      since: Date?,
      until: Date?,
      host: String,
      session: String,
      event: String?,
      requestId: String? = nil,
      badgeCount: Int = 0,
      art: String?,
      pixelArt: Bool,
      tint: UInt32,
      tintDark: UInt32,
      canStop: Bool,
      stopLabel: String,
      staleLabel: String,
      approveLabel: String = "Allow",
      declineLabel: String = "Deny"
    ) {
      self.kind = kind
      self.mood = mood
      self.title = title
      self.text = text
      self.chip = chip
      self.since = since
      self.until = until
      self.host = host
      self.session = session
      self.event = event
      self.requestId = requestId
      self.badgeCount = badgeCount
      self.art = art
      self.pixelArt = pixelArt
      self.tint = tint
      self.tintDark = tintDark
      self.canStop = canStop
      self.stopLabel = stopLabel
      self.staleLabel = staleLabel
      self.approveLabel = approveLabel
      self.declineLabel = declineLabel
    }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      kind = try c.decode(String.self, forKey: .kind)
      mood = try c.decode(String.self, forKey: .mood)
      title = try c.decode(String.self, forKey: .title)
      text = try c.decode(String.self, forKey: .text)
      chip = try c.decode(String.self, forKey: .chip)
      since = try c.decodeIfPresent(Date.self, forKey: .since)
      until = try c.decodeIfPresent(Date.self, forKey: .until)
      host = try c.decode(String.self, forKey: .host)
      session = try c.decode(String.self, forKey: .session)
      event = try c.decodeIfPresent(String.self, forKey: .event)
      requestId = try c.decodeIfPresent(String.self, forKey: .requestId)
      badgeCount = try c.decodeIfPresent(Int.self, forKey: .badgeCount) ?? 0
      art = try c.decodeIfPresent(String.self, forKey: .art)
      pixelArt = try c.decodeIfPresent(Bool.self, forKey: .pixelArt) ?? false
      tint = try c.decode(UInt32.self, forKey: .tint)
      tintDark = try c.decode(UInt32.self, forKey: .tintDark)
      canStop = try c.decodeIfPresent(Bool.self, forKey: .canStop) ?? false
      stopLabel = try c.decodeIfPresent(String.self, forKey: .stopLabel) ?? "Stop"
      staleLabel = try c.decodeIfPresent(String.self, forKey: .staleLabel) ?? "Not updating"
      approveLabel = try c.decodeIfPresent(String.self, forKey: .approveLabel) ?? "Allow"
      declineLabel = try c.decodeIfPresent(String.self, forKey: .declineLabel) ?? "Deny"
    }

    var isRunning: Bool { kind == "running" }

    var isWaiting: Bool { kind == "waiting" }

    var isOngoing: Bool { isRunning || isWaiting }

    var running: Bool { isOngoing }

    var canApproveInline: Bool {
      isWaiting && (requestId.map { !$0.isEmpty } ?? false)
    }

    var url: URL? {
      var parts = URLComponents()
      parts.scheme = "pua"
      parts.host = "live"
      let eventValue = requestId ?? event
      parts.queryItems = [URLQueryItem(name: "host", value: host), URLQueryItem(name: "sessionId", value: session)]
        + (eventValue.map { [URLQueryItem(name: "eventId", value: $0)] } ?? [])
      return parts.url
    }
  }
}

enum LiveArtStore {
  static let maxBytes = 262_144
  private static let service = "dsh.live.art.v1"

  private struct Stored: Codable {
    let key: String
    let png: Data
  }

  private static func query() -> [String: Any]? {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "DSHCompanionAccessGroup") as? String,
      !group.isEmpty, !group.contains("$(") else { return nil }
    return [kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service, kSecAttrAccount as String: "pet",
      kSecAttrAccessGroup as String: group]
  }

  static func load(_ key: String) -> Data? {
    guard var request = query() else { return nil }
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data, data.count <= maxBytes + 4096,
      let stored = try? PropertyListDecoder().decode(Stored.self, from: data), stored.key == key
    else { return nil }
    return stored.png
  }

  @discardableResult
  static func save(key: String, png: Data) -> OSStatus {
    guard png.count <= maxBytes, var request = query() else { return errSecParam }
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    guard let data = try? encoder.encode(Stored(key: key, png: png)) else { return errSecParam }
    let attributes: [String: Any] = [kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    let status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
    guard status == errSecItemNotFound else { return status }
    request.merge(attributes) { _, new in new }
    return SecItemAdd(request as CFDictionary, nil)
  }
}

@available(iOS 17.0, *)
struct DSHLiveStopIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "Stop"
  static var isDiscoverable: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Host")
  var host: String

  @Parameter(title: "Conversation")
  var session: String

  static var handler: ((String, String) async -> Void)?

  init() {}

  init(host: String, session: String) {
    self.host = host
    self.session = session
  }

  func perform() async throws -> some IntentResult {
    await Self.handler?(host, session)
    return .result()
  }
}

@available(iOS 17.0, *)
struct DSHLiveApprovalIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "Respond to Approval"
  static var isDiscoverable: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Host")
  var host: String

  @Parameter(title: "Conversation")
  var sessionId: String

  @Parameter(title: "Request")
  var requestId: String

  @Parameter(title: "Decision")
  var decision: String

  static var handler: ((String, String, String, String) async -> Void)?

  init() {}

  init(host: String, sessionId: String, requestId: String, decision: String) {
    self.host = host
    self.sessionId = sessionId
    self.requestId = requestId
    self.decision = decision
  }

  func perform() async throws -> some IntentResult {
    await Self.handler?(host, sessionId, requestId, decision)
    return .result()
  }
}
