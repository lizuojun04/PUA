import Flutter


final class UsageChannel {
  private let channel: FlutterMethodChannel

  init(messenger: any FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "dsh/usage", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "device" else { return result(FlutterMethodNotImplemented) }
      var device: [String: Any] = [
        "sdk": ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
        "abi": AppFacts.abi,
        "maker": "apple",
      ]
      if let name = AppFacts.versionName { device["versionName"] = name }
      if let code = AppFacts.versionCode { device["versionCode"] = code }
      result(device)
    }
  }
}
