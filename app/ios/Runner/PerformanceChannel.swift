import Flutter
import UIKit


final class PerformanceChannel: NSObject, FlutterStreamHandler {
  private static let lowMemoryBytes: UInt64 = 3584 * 1024 * 1024

  private let methods: FlutterMethodChannel
  private let events: FlutterEventChannel
  private let device = PerformanceChannel.readDevice()
  private var sink: FlutterEventSink?
  private var policy = ThermalPolicy()
  private var lowPower = false
  private var sequence = 0
  private var recovery: DispatchWorkItem?

  init(messenger: any FlutterBinaryMessenger) {
    methods = FlutterMethodChannel(name: "dsh/performance", binaryMessenger: messenger)
    events = FlutterEventChannel(name: "dsh/performance/events", binaryMessenger: messenger)
    super.init()
    events.setStreamHandler(self)
    methods.setMethodCallHandler { [weak self] call, result in
      guard call.method == "snapshot", let self else { return result(FlutterMethodNotImplemented) }
      self.refresh()
      result(self.snapshot())
    }
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(changed), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
    center.addObserver(self, selector: #selector(changed), name: .NSProcessInfoPowerStateDidChange, object: nil)
    center.addObserver(self, selector: #selector(changed), name: UIApplication.didBecomeActiveNotification, object: nil)
    refresh()
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    events(snapshot())
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  @objc private func changed() {
    onMain { [weak self] in self?.refresh() }
  }

  private func refresh() {
    let info = ProcessInfo.processInfo
    let thermalChanged = policy.update(info.thermalState, now: info.systemUptime)
    let powerChanged = info.isLowPowerModeEnabled != lowPower
    lowPower = info.isLowPowerModeEnabled
    scheduleRecovery()
    if thermalChanged || powerChanged {
      sequence += 1
      sink?(snapshot())
    }
  }

  private func scheduleRecovery() {
    recovery?.cancel()
    recovery = nil
    guard let since = policy.coolSince else { return }
    let work = DispatchWorkItem { [weak self] in self?.refresh() }
    recovery = work
    let wait = max(since + ThermalPolicy.recovery - ProcessInfo.processInfo.systemUptime, 0.001)
    DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
  }

  private func snapshot() -> [String: Any] {
    var thermal: [String: Any] = [
      "platform": "ios",
      "supported": true,
      "listening": true,
      "lightweight": policy.lightweight || lowPower,
      "thermalLightweight": policy.lightweight,
      "lowPowerMode": lowPower,
      "level": policy.level,
      "recoveryAfterMs": Int(ThermalPolicy.recovery * 1000),
    ]
    if let status = policy.state?.rawValue { thermal["status"] = status }
    if let since = policy.coolSince { thermal["coolSinceUptimeMs"] = Int(since * 1000) }
    return ["sequence": sequence, "device": device, "thermal": thermal]
  }

  private static func readDevice() -> [String: Any] {
    let info = ProcessInfo.processInfo
    let memory = info.physicalMemory
    let cores = info.processorCount
    let lowMemory = memory > 0 && memory < lowMemoryBytes
    let fewCores = cores > 0 && cores <= 2
    var reasons: [String] = []
    if lowMemory { reasons.append("memory_below_3_5_gib") }
    if fewCores { reasons.append("at_most_two_cores") }
    if reasons.isEmpty { reasons.append("no_low_tier_evidence") }
    return [
      "policyVersion": 1,
      "platform": "ios",
      "tier": lowMemory || fewCores ? "low" : "medium",
      "reasons": reasons,
      "totalMemoryBytes": Int(clamping: memory),
      "cpuCores": cores,
      "availableProcessors": info.activeProcessorCount,
      "cpuMaxKhz": [Int](),
      "cached": false,
      "measuredAtMs": Int(Date().timeIntervalSince1970 * 1000),
      "apiVersion": info.operatingSystemVersion.majorVersion,
    ]
  }
}

private struct ThermalPolicy {
  static let recovery: TimeInterval = 30

  private(set) var state: ProcessInfo.ThermalState?
  private(set) var lightweight = false
  private(set) var coolSince: TimeInterval?

  var level: String {
    switch state {
    case .nominal: return "nominal"
    case .fair: return "fair"
    case .serious: return "serious"
    case .critical: return "critical"
    default: return "unknown"
    }
  }

  mutating func update(_ value: ProcessInfo.ThermalState, now: TimeInterval) -> Bool {
    let before = (state, lightweight, coolSince)
    switch value {
    case .serious, .critical:
      lightweight = true
      coolSince = nil
    case .nominal, .fair:
      if lightweight {
        if let since = coolSince {
          if now - since >= Self.recovery {
            lightweight = false
            coolSince = nil
          }
        } else {
          coolSince = now
        }
      }
    @unknown default:
      return false
    }
    state = value
    return before.0 != state || before.1 != lightweight || before.2 != coolSince
  }
}
