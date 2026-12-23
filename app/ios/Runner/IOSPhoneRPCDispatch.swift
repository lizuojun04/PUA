import Foundation

enum IOSPhoneRPCDispatchError: Error {
  case notAdmitted
  case invalidated
}

@MainActor
enum IOSPhoneRPCDispatch {
  typealias Send = @MainActor (URLRequest) async throws -> (Data, URLResponse)

  static func perform(_ request: URLRequest, permitted: @escaping () -> Bool,
                      send: @escaping Send) async throws -> (Data, URLResponse) {
    guard !Task.isCancelled, permitted() else { throw IOSPhoneRPCDispatchError.notAdmitted }
    let transfer = Task { @MainActor in
      guard !Task.isCancelled, permitted() else { throw IOSPhoneRPCDispatchError.notAdmitted }
      return try await send(request)
    }
    let monitor = Task { @MainActor in
      while !Task.isCancelled {
        guard permitted() else { transfer.cancel(); return }
        do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
      }
    }
    defer { monitor.cancel() }
    let result = try await withTaskCancellationHandler(operation: {
      try await transfer.value
    }, onCancel: { transfer.cancel() })
    guard !Task.isCancelled, !transfer.isCancelled, permitted() else { throw IOSPhoneRPCDispatchError.invalidated }
    return result
  }
}
