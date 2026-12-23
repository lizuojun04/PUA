import ActivityKit
import Flutter
import UIKit

final class IOSLiveActivity {
  static let shared = IOSLiveActivity()

  private struct PendingStop {
    let host: String
    let session: String
    let deadline: Date
    let finish: () -> Void
  }

  private struct PendingApproval {
    let id: UUID
    let finish: () -> Void
  }

  weak var channel: FlutterMethodChannel?
  private var engine: AnyObject?
  private var pendingStops: [PendingStop] = []
  private var pendingApprovals: [String: [PendingApproval]] = [:]

  private init() {
    if #available(iOS 17.0, *) {
      DSHLiveStopIntent.handler = { host, session in
        await IOSLiveActivity.shared.stop(host: host, session: session)
      }
      DSHLiveApprovalIntent.handler = { host, sessionId, requestId, decision in
        await IOSLiveActivity.shared.approve(
          host: host, sessionId: sessionId, requestId: requestId, decision: decision)
      }
    }
  }

  func prepare() {
    NotifyChannel.registerCategories()
    if #available(iOS 16.2, *) {
      current.prepareOnLaunch()
    }
  }

  func attach(channel: FlutterMethodChannel) {
    let work = {
      self.channel = channel
      guard !self.pendingStops.isEmpty else { return }
      let now = Date()
      let queued = self.pendingStops
      self.pendingStops.removeAll()
      for item in queued where item.deadline > now {
        channel.invokeMethod("liveStop", arguments: ["host": item.host, "sessionId": item.session]) { _ in
          item.finish()
        }
      }
    }
    if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
  }

  func status(fresh: Bool = false) -> [String: Any] {
    _ = fresh
    guard #available(iOS 16.2, *),
      UIDevice.current.userInterfaceIdiom == .phone || ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 17, minorVersion: 0, patchVersion: 0))
    else {
      return [
        "supported": false,
        "allowed": false,
        "settings": false,
        "backend": "none",
        "channelBlocked": false,
      ]
    }
    return [
      "supported": true,
      "allowed": ActivityAuthorizationInfo().areActivitiesEnabled,
      "settings": true,
      "backend": "activitykit",
      "channelBlocked": false,
    ]
  }

  func live(_ args: [String: Any]) {
    guard #available(iOS 16.2, *) else { return }
    current.apply(args)
  }

  static func tap(_ url: URL) -> [AnyHashable: Any]? {
    guard url.scheme == "pua", url.host == "live",
      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
    func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
    guard let session = value("sessionId"), !session.isEmpty, session.count <= 200 else { return nil }
    var tap: [AnyHashable: Any] = ["sessionId": session, "kind": "live"]
    if let host = value("host") { tap["host"] = host }
    if let event = value("eventId") { tap["eventId"] = event }
    return tap
  }

  @available(iOS 16.2, *)
  private var current: LiveActivityEngine {
    if let engine = engine as? LiveActivityEngine { return engine }
    let made = LiveActivityEngine()
    engine = made
    return made
  }

  private func stop(host: String, session: String) async {
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      DispatchQueue.main.async {
        var finished = false
        let finish = {
          guard !finished else { return }
          finished = true
          done.resume()
        }
        let deadline = Date().addingTimeInterval(10)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: finish)
        if let channel = self.channel {
          channel.invokeMethod("liveStop", arguments: ["host": host, "sessionId": session]) { _ in finish() }
        } else {
          let now = Date()
          self.pendingStops.removeAll { $0.deadline <= now }
          self.pendingStops.append(PendingStop(host: host, session: session, deadline: deadline, finish: finish))
        }
      }
    }
  }

  private func approve(host: String, sessionId: String, requestId: String, decision: String) async {
    guard !requestId.isEmpty, decision == "allowed-once" || decision == "rejected" else { return }
    let group = NotifyChannel.group(host: host, sessionId: sessionId)
    let payload: [AnyHashable: Any] = [
      "kind": "approval",
      "host": host,
      "sessionId": sessionId,
      "requestId": requestId,
      "eventId": requestId,
      "group": group,
      "key": requestId,
      "decision": decision,
    ]
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      DispatchQueue.main.async {
        var finished = false
        let token = UUID()
        let finish = {
          guard !finished else { return }
          finished = true
          self.pendingApprovals[requestId]?.removeAll { $0.id == token }
          if self.pendingApprovals[requestId]?.isEmpty == true {
            self.pendingApprovals.removeValue(forKey: requestId)
          }
          done.resume()
        }
        self.pendingApprovals[requestId, default: []].append(PendingApproval(id: token, finish: finish))
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: finish)
        NotifyActions.shared.deliver(payload)
      }
    }
  }

  func completeApproval(requestId: String) {
    guard !requestId.isEmpty else { return }
    let work = {
      guard let waiters = self.pendingApprovals.removeValue(forKey: requestId) else { return }
      for waiter in waiters { waiter.finish() }
    }
    if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
  }
}

@available(iOS 16.2, *)
private final class LiveActivityEngine {
  private typealias State = DSHLiveAttributes.ContentState

  private var latest: [String: Any] = [:]
  private var tail: Task<Void, Never>?
  private var episode: String?
  private var dismissed = false
  private var shown = false
  private var receivedPush = false
  private var orphanCleanup: Timer?
  private var runs: [String: (since: Date, until: Date?)] = [:]
  private var runOrder: [String] = []
  private var refresh: Timer?
  private var hold: Timer?

  init() {
    NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.cameToFront() }
  }

  func prepareOnLaunch() {
    enqueue { engine in
      guard !engine.receivedPush, engine.orphanCleanup == nil else { return }
      guard !Activity<DSHLiveAttributes>.activities.isEmpty else { return }
      engine.orphanCleanup = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] timer in
        self?.enqueue { current in
          guard current.orphanCleanup === timer else { return }
          current.orphanCleanup = nil
          guard !current.receivedPush else { return }
          for activity in Activity<DSHLiveAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
          }
        }
      }
    }
  }

  func apply(_ args: [String: Any]) {
    let push = [
      "enabled", "packId", "activity", "hasActiveRuns", "requestId", "approveLabel", "declineLabel", "badgeCount",
    ]
    for key in push { latest[key] = args[key] }
    for (key, value) in args where !push.contains(key) && key != "art" && key != "forceRefresh" {
      latest[key] = value
    }
    let art = (args["art"] as? FlutterStandardTypedData)?.data
    let activityDict = args["activity"] as? [String: Any]
    let forceRefresh = (args["forceRefresh"] as? Bool == true)
      || (activityDict?["forceRefresh"] as? Bool == true)
    let snapshot = latest
    enqueue { engine in
      engine.receivedPush = true
      engine.orphanCleanup?.invalidate()
      engine.orphanCleanup = nil
      await engine.render(snapshot, art: art, forceRefresh: forceRefresh)
    }
  }

  private func enqueue(_ work: @escaping @MainActor (LiveActivityEngine) async -> Void) {
    let previous = tail
    tail = Task { @MainActor in
      await previous?.value
      await work(self)
    }
  }

  @MainActor
  private func render(_ args: [String: Any], art: Data?, forceRefresh: Bool = false, mayHold: Bool = true) async {
    let all = Activity<DSHLiveAttributes>.activities
    let live = all.filter { $0.activityState == .active || $0.activityState == .stale }
    let enabled = args["enabled"] as? Bool == true
    guard enabled, let state = content(args) else {
      if enabled, mayHold, UIApplication.shared.applicationState != .active,
        live.contains(where: { $0.content.state.isRunning }) {
        holdForResult()
        return
      }
      await finish(all)
      return
    }
    hold?.invalidate()
    hold = nil
    let activityDict = args["activity"] as? [String: Any]
    let hasActiveRuns = (args["hasActiveRuns"] as? Bool)
      ?? (activityDict?["hasActiveRuns"] as? Bool)
      ?? false
    if let art, let key = state.art { LiveArtStore.save(key: key, png: art) }
    if let activity = live.first {
      for extra in live.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
      episode = state.session
      keepFresh(state)
      if !state.isOngoing && UIApplication.shared.applicationState != .active && !hasActiveRuns {
        await activity.end(ActivityContent(state: state, staleDate: nil),
          dismissalPolicy: .after(Date().addingTimeInterval(15 * 60)))
        shown = false
      } else {
        let needsUpdate = forceRefresh
          || activity.content.state != state
          || (state.isRunning && activity.activityState == .stale)
        if needsUpdate {
          await activity.update(ActivityContent(state: state, staleDate: staleDate(state)))
        }
        shown = true
      }
      return
    }
    guard state.isOngoing else { return }
    if shown {
      shown = false
      dismissed = true
    }
    if state.session != episode {
      episode = state.session
      dismissed = false
    }
    guard !dismissed else { return }
    guard UIApplication.shared.applicationState == .active else { return }
    for old in all { await old.end(nil, dismissalPolicy: .immediate) }
    do {
      _ = try Activity.request(attributes: DSHLiveAttributes(),
        content: ActivityContent(state: state, staleDate: staleDate(state)), pushType: nil)
      shown = true
      keepFresh(state)
    } catch {
      NSLog("dsh live activity: not started (%@)", String(describing: error))
    }
  }

  @MainActor
  private func holdForResult() {
    guard hold == nil else { return }
    hold = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] timer in
      self?.enqueue { engine in
        guard engine.hold === timer else { return }
        engine.hold = nil
        await engine.render(engine.latest, art: nil, mayHold: false)
      }
    }
  }

  @MainActor
  private func finish(_ all: [Activity<DSHLiveAttributes>]) async {
    episode = nil
    dismissed = false
    shown = false
    runs.removeAll()
    runOrder.removeAll()
    refresh?.invalidate()
    refresh = nil
    hold?.invalidate()
    hold = nil
    let away = UIApplication.shared.applicationState != .active
    for activity in all {
      switch activity.activityState {
      case .active, .stale:
        let last = activity.content.state
        let keep = away && !last.isOngoing
        await activity.end(ActivityContent(state: last, staleDate: nil),
          dismissalPolicy: keep ? .after(Date().addingTimeInterval(15 * 60)) : .immediate)
      case .ended where !away:
        await activity.end(nil, dismissalPolicy: .immediate)
      default:
        break
      }
    }
  }

  private func cameToFront() {
    NotifyChannel.clearBadge()
    enqueue { engine in
      for activity in Activity<DSHLiveAttributes>.activities where activity.activityState == .ended {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
      guard engine.receivedPush else { return }
      await engine.render(engine.latest, art: nil, forceRefresh: false)
    }
  }

  @MainActor
  private func keepFresh(_ state: State) {
    guard state.isRunning else {
      refresh?.invalidate()
      refresh = nil
      return
    }
    guard refresh == nil else { return }
    refresh = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
      self?.enqueue { engine in
        for activity in Activity<DSHLiveAttributes>.activities
        where activity.activityState == .active || activity.activityState == .stale {
          let state = activity.content.state
          guard state.isRunning else { continue }
          await activity.update(ActivityContent(state: state, staleDate: engine.staleDate(state)))
        }
      }
    }
  }

  private func staleDate(_ state: State) -> Date? {
    state.isRunning ? Date().addingTimeInterval(150) : nil
  }

  private func rememberRun(key: String, since: Date, until: Date?) {
    runs[key] = (since, until)
    runOrder.removeAll { $0 == key }
    runOrder.append(key)
    while runOrder.count > 32 {
      let oldest = runOrder.removeFirst()
      runs.removeValue(forKey: oldest)
    }
  }

  private func content(_ args: [String: Any]) -> State? {
    guard let activity = args["activity"] as? [String: Any],
      let kind = activity["kind"] as? String, ["running", "waiting", "done", "failed"].contains(kind),
      let session = activity["sessionId"] as? String, !session.isEmpty, session.count <= 200,
      let host = activity["host"] as? String, host.count <= 512 else { return nil }
    func text(_ value: Any?, _ limit: Int) -> String { String((value as? String ?? "").prefix(limit)) }
    func nonEmpty(_ value: Any?, _ limit: Int) -> String? {
      let s = text(value, limit)
      return s.isEmpty ? nil : s
    }
    func color(_ value: Any?) -> UInt32? { (value as? NSNumber).map { UInt32(truncatingIfNeeded: $0.int64Value) } }
    let labels = args["labels"] as? [String: Any] ?? [:]
    let locale = (args["locale"] as? String) ?? (activity["locale"] as? String)
    let started = (activity["sinceMs"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    let runKey = "\(host)|\(session)"
    var since = started, until: Date?
    if kind == "done" || kind == "failed" {
      if let known = runs[runKey] {
        let end = known.until ?? max(Date(), known.since)
        rememberRun(key: runKey, since: known.since, until: end)
        since = known.since
        until = end
      }
    } else if let started {
      rememberRun(key: runKey, since: started, until: nil)
    }
    let event = (activity["eventId"] as? String).flatMap { $0.isEmpty || $0.count > 200 ? nil : $0 }
    let rawRequestId = (args["requestId"] as? String) ?? (activity["requestId"] as? String)
    let requestId = kind == "waiting" ? rawRequestId.flatMap { $0.isEmpty || $0.count > 200 ? nil : $0 } : nil
    let rawBadge = (args["badgeCount"] as? NSNumber)?.intValue ?? (activity["badgeCount"] as? NSNumber)?.intValue ?? 0
    let badgeCount = max(0, min(rawBadge, 99))
    let art = args["packId"] is String ? (args["artKey"] as? String).flatMap { $0.count <= 200 ? $0 : nil } : nil
    let stopLabel = nonEmpty(labels["stop"], 16) ?? AppLocalizer.string("Stop", locale: locale)
    let staleLabel = nonEmpty(labels["stale"], 60) ?? AppLocalizer.string("Not updating · open the app", locale: locale)
    let approveLabel = nonEmpty(args["approveLabel"], 20)
      ?? nonEmpty(activity["approveLabel"], 20)
      ?? nonEmpty(labels["approve"], 20)
      ?? AppLocalizer.string("Allow", locale: locale)
    let declineLabel = nonEmpty(args["declineLabel"], 20)
      ?? nonEmpty(activity["declineLabel"], 20)
      ?? nonEmpty(labels["decline"], 20)
      ?? AppLocalizer.string("Deny", locale: locale)
    return State(
      kind: kind,
      mood: text(activity["mood"], 24),
      title: text(activity["title"], 80),
      text: text(activity["text"], 120),
      chip: text(activity["chip"], 24),
      since: since,
      until: until,
      host: host,
      session: session,
      event: event,
      requestId: requestId,
      badgeCount: badgeCount,
      art: art,
      pixelArt: args["artPixel"] as? Bool ?? false,
      tint: color(args["tint"]) ?? 0xFF6F8FB3,
      tintDark: color(args["tintDark"]) ?? 0xFF9DB8D9,
      canStop: args["canStop"] as? Bool ?? false,
      stopLabel: stopLabel,
      staleLabel: staleLabel,
      approveLabel: approveLabel,
      declineLabel: declineLabel
    )
  }
}
