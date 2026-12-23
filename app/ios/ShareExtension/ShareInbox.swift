import Foundation

enum ShareInbox {
  static let group = "group.io.github.ccch1mneyyy.dshgo"

  static let wakeUp = URL(string: "pua://ios-share-inbox")!

  static let manifestName = "manifest.json"

  static let unfinishedPrefix = "."

  static var folder: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
      .appendingPathComponent("share-inbox", isDirectory: true)
  }

  static func unique(_ name: String, in folder: URL) -> URL {
    let stem = (name as NSString).deletingPathExtension
    let suffix = (name as NSString).pathExtension
    var candidate = name
    var count = 1
    while candidate == manifestName
      || FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path)
    {
      count += 1
      candidate = suffix.isEmpty ? "\(stem) \(count)" : "\(stem) \(count).\(suffix)"
    }
    return folder.appendingPathComponent(candidate)
  }

  struct Manifest: Codable {
    struct File: Codable {
      var name: String
      var mime: String?
    }

    struct Skipped: Codable {
      var name: String?

      var reason: String
    }

    var text: String?
    var subject: String?
    var files: [File] = []
    var skipped: [Skipped] = []
  }
}
