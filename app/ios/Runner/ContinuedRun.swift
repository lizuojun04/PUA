import BackgroundTasks
import UIKit

final class ContinuedRun {
  var onChange: ((Bool) -> Void)?

  private var wanted = false
  private var spent = false
  private var submitted: String?
  private var task: BGTask?
  private var progress: Timer?

  init() {
    NotificationCenter.default.addObserver(
      self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(willResignActive), name: UIApplication.willResignActiveNotification, object: nil)
  }

  func update(running: Bool) {
    guard running != wanted else { return }
    wanted = running
    trace(running ? "requested" : "idle")
    if running {
      spent = false
    } else {
      finish(success: true)
    }
  }

  @objc private func willResignActive() {
    if wanted { submit() }
  }

  @objc private func becameActive() {
    finish(success: true)
  }

  private func submit() {
    guard #available(iOS 26.0, *), !spent, task == nil, submitted == nil,
      UIApplication.shared.applicationState != .background
    else { return }
    let identifier = "\(Bundle.main.bundleIdentifier ?? "dsh").continued.\(UUID().uuidString)"
    let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
      guard let self, let task = task as? BGContinuedProcessingTask else {
        task.setTaskCompleted(success: false)
        return
      }
      self.started(task)
    }
    guard registered else { trace("registration-failed"); return }
    let request = BGContinuedProcessingTaskRequest(
      identifier: identifier,
      title: String(localized: "PUA is working"),
      subtitle: String(localized: "This conversation is still going"))
    request.strategy = .fail
    submitted = identifier
    do {
      try BGTaskScheduler.shared.submit(request)
      trace("submitted")
    } catch {
      if submitted == identifier { submitted = nil }
      trace("submit-failed-\((error as NSError).code)")
    }
  }

  @available(iOS 26.0, *)
  private func started(_ task: BGContinuedProcessingTask) {
    guard wanted, task.identifier == submitted else {
      task.setTaskCompleted(success: false)
      return
    }
    submitted = nil
    self.task = task
    trace("running")
    task.expirationHandler = { [weak self, weak task] in
      DispatchQueue.main.async {
        guard let self, let task, self.task === task else { return }
        self.spent = true
        self.trace("expired")
        self.finish(success: false)
      }
    }
    task.progress.totalUnitCount = 1_000_000
    progress = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak task] _ in
      task?.progress.completedUnitCount += 1
    }
    onChange?(true)
  }

  private func trace(_ stage: String) {
    guard let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
    let file = directory.appendingPathComponent("dsh-background-task.log")
    let previous = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    let line = "\(Date().timeIntervalSince1970) continued \(stage)\n"
    try? (String(previous.suffix(8192)) + line).write(to: file, atomically: true, encoding: .utf8)
  }

  private func finish(success: Bool) {
    progress?.invalidate()
    progress = nil
    if let submitted {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: submitted)
      self.submitted = nil
    }
    guard let running = task else { return }
    task = nil
    running.setTaskCompleted(success: success)
    onChange?(false)
  }
}
