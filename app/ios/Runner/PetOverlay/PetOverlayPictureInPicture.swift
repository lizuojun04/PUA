import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import UIKit

final class PetOverlayVideoView: UIView {
  override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
  var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
}

@MainActor
final class PetOverlayPictureInPicture: NSObject,
  AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
  let sourceView = PetOverlayVideoView()
  var onChange: (() -> Void)?
  var onRecoveryPossible: (() -> Void)?
  var onFailure: ((String) -> Void)?
  var onUnexpectedStop: (() -> Void)?
  var onSetPlaying: ((Bool) -> Bool)?
  var onRestore: ((@escaping (Bool) -> Void) -> Void)?
  var onRenderSize: ((CGSize) -> Void)?

  private var picture: AVPictureInPictureController?
  private var observations: [NSKeyValueObservation] = []
  private var notifications: [NSObjectProtocol] = []
  private let audioCoordinator = IOSAudioSessionCoordinator.shared
  private let audio = IOSAudioSessionLease(role: .pictureInPicture)
  private var lastAudioMayPrepare = true
  private var lastAudioAvailability: UUID?
  private var requested = false
  private var expectedStop = false
  private var restoring = false
  private var starting = false
  private var playbackPaused = false
  private var timebase: CMTimebase?

  var supported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }
  var possible: Bool { picture?.isPictureInPicturePossible == true }
  var active: Bool { picture?.isPictureInPictureActive == true }
  var suspended: Bool { picture?.isPictureInPictureSuspended == true }
  var audioConfigured: Bool { audio.isValid }
  var audioMayPrepare: Bool { audioPreparationBlocker == nil }
  var audioPreparationBlocker: String? {
    if audio.isValid { return nil }
    return audioCoordinator.blocker(for: .pictureInPicture).map(Self.audioFailureCode)
  }
  var keepingAlive: Bool { requested && active && !suspended && !playbackPaused && audioConfigured }
  var inlineVisible: Bool {
    guard let window = sourceView.window, !window.isHidden,
      sourceView.bounds.width >= 80, sourceView.bounds.height >= 50,
      sourceView.convert(sourceView.bounds, to: window).intersects(window.bounds) else { return false }
    var current: UIView? = sourceView
    while let view = current {
      if view.isHidden || view.alpha < 0.99 { return false }
      current = view.superview
    }
    return true
  }

  override init() {
    super.init()
    lastAudioMayPrepare = audioMayPrepare
    lastAudioAvailability = audioCoordinator.availabilityGeneration
    audio.onRevoked = { [weak self] reason in
      guard let self else { return }
      self.lastAudioMayPrepare = false
      let code: String
      switch reason {
      case .interrupted, .routeLost: code = "overlay_audio_interrupted"
      case .mediaReset: code = "overlay_media_reset"
      case .preempted, .replaced: code = "overlay_audio_replaced"
      }
      self.fail(code)
    }
    sourceView.isUserInteractionEnabled = false
    sourceView.accessibilityElementsHidden = true
    sourceView.backgroundColor = .black
    sourceView.clipsToBounds = true
    sourceView.layer.cornerRadius = 10
    sourceView.displayLayer.videoGravity = .resizeAspect
    var base: CMTimebase?
    if CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault,
      sourceClock: CMClockGetHostTimeClock(), timebaseOut: &base) == noErr, let base {
      timebase = base
      CMTimebaseSetTime(base, time: CMClockGetTime(CMClockGetHostTimeClock()))
      CMTimebaseSetRate(base, rate: 1)
      sourceView.displayLayer.controlTimebase = base
    }
    guard supported else { return }
    let source = AVPictureInPictureController.ContentSource(
      sampleBufferDisplayLayer: sourceView.displayLayer, playbackDelegate: self)
    let controller = AVPictureInPictureController(contentSource: source)
    controller.delegate = self
    controller.requiresLinearPlayback = true
    controller.canStartPictureInPictureAutomaticallyFromInline = false
    picture = controller
    observations = [
      controller.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] _, _ in
        DispatchQueue.main.async { self?.onChange?() }
      },
      controller.observe(\.isPictureInPictureSuspended, options: [.new]) { [weak self] _, _ in
        DispatchQueue.main.async { self?.onChange?() }
      },
    ]
    let center = NotificationCenter.default
    notifications.append(center.addObserver(forName: IOSAudioSessionCoordinator.availabilityChanged,
      object: audioCoordinator, queue: .main) { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        let generation = self.audioCoordinator.availabilityGeneration
        let mayPrepare = self.audioMayPrepare
        let recovered = mayPrepare && (!self.lastAudioMayPrepare || self.lastAudioAvailability != generation)
        self.lastAudioMayPrepare = mayPrepare
        self.lastAudioAvailability = generation
        if recovered { self.onRecoveryPossible?() }
        else { self.onChange?() }
      }
    })
  }

  func retryAfterForeground() {
    guard UIApplication.shared.applicationState == .active,
      UIApplication.shared.isProtectedDataAvailable else { return }
    audioCoordinator.retry(userInitiated: false)
    lastAudioMayPrepare = audioMayPrepare
  }

  func retryFromUser() {
    guard UIApplication.shared.applicationState == .active,
      UIApplication.shared.isProtectedDataAvailable else { return }
    audioCoordinator.retry(userInitiated: true)
    lastAudioMayPrepare = audioMayPrepare
  }

  func prepareInline() throws {
    guard supported, picture != nil, timebase != nil else {
      throw PetOverlayPackFailure("overlay_unsupported")
    }
    guard inlineVisible else {
      throw PetOverlayPackFailure("overlay_source_missing")
    }
    guard !(expectedStop && (active || starting)) else { return }
    try acquireAudio()
    requested = true
    picture?.canStartPictureInPictureAutomaticallyFromInline = true
  }

  func startFromUser() -> Bool {
    guard UIApplication.shared.applicationState == .active, requested, possible else { return false }
    picture?.startPictureInPicture()
    return true
  }

  func setPaused(_ paused: Bool) {
    guard playbackPaused != paused else { return }
    playbackPaused = paused
    picture?.invalidatePlaybackState()
    onChange?()
  }

  func stop(keepInline: Bool = false) {
    requested = keepInline
    picture?.canStartPictureInPictureAutomaticallyFromInline = keepInline
    expectedStop = true
    if active || starting {
      picture?.stopPictureInPicture()
    } else if !keepInline {
      releaseAudio()
      sourceView.displayLayer.flushAndRemoveImage()
    }
    onChange?()
  }

  func enqueue(_ image: CGImage) throws -> Bool {
    let layer = sourceView.displayLayer
    if layer.status == .failed { layer.flushAndRemoveImage() }
    guard layer.isReadyForMoreMediaData else { return false }
    layer.enqueue(try Self.sampleBuffer(from: image))
    return true
  }

  static func sampleBuffer(from image: CGImage) throws -> CMSampleBuffer {
    var optionalBuffer: CVPixelBuffer?
    let attributes: [CFString: Any] = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
    ]
    guard CVPixelBufferCreate(kCFAllocatorDefault, image.width, image.height,
      kCVPixelFormatType_32BGRA, attributes as CFDictionary, &optionalBuffer) == kCVReturnSuccess,
      let buffer = optionalBuffer else { throw PetOverlayPackFailure("overlay_buffer_failed") }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
      width: image.width, height: image.height, bitsPerComponent: 8,
      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
      else { throw PetOverlayPackFailure("overlay_buffer_failed") }
    context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))
    var format: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
      imageBuffer: buffer, formatDescriptionOut: &format) == noErr, let format else {
      throw PetOverlayPackFailure("overlay_buffer_failed")
    }
    var timing = CMSampleTimingInfo(duration: .invalid,
      presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
    var optionalSample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
      imageBuffer: buffer, formatDescription: format, sampleTiming: &timing,
      sampleBufferOut: &optionalSample) == noErr, let sample = optionalSample else {
      throw PetOverlayPackFailure("overlay_buffer_failed")
    }
    if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) {
      let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
      CFDictionarySetValue(dictionary,
        Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
        Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
    return sample
  }

  private func acquireAudio() throws {
    if let blocker = audioPreparationBlocker { throw PetOverlayPackFailure(blocker) }
    do {
      try audio.acquire()
    } catch {
      throw PetOverlayPackFailure(Self.audioFailureCode((error as? IOSAudioSessionFailure) ?? .audio))
    }
  }

  private static func audioFailureCode(_ failure: IOSAudioSessionFailure) -> String {
    switch failure {
    case .busy: return "overlay_audio_busy"
    case .interrupted: return "overlay_audio_interrupted"
    case .userActionRequired: return "overlay_media_reset"
    case .replaced: return "overlay_audio_replaced"
    case .audio: return "overlay_audio_failed"
    }
  }

  private func releaseAudio() { audio.release() }

  private func fail(_ code: String) {
    stop()
    onFailure?(code)
  }

  func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
    starting = true
    expectedStop = false
    restoring = false
    onChange?()
  }

  func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
    starting = false
    if !requested { stop(); return }
    onChange?()
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error) {
    starting = false
    fail("overlay_pip_start_failed")
  }

  func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
    starting = false
    let stoppedAsRequested = expectedStop
    let userClosed = !expectedStop && !restoring
    expectedStop = false
    restoring = false
    if !requested || userClosed { requested = false; releaseAudio() }
    if userClosed { onUnexpectedStop?() }
    onChange?()
    if stoppedAsRequested && audioMayPrepare { onRecoveryPossible?() }
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
    restoring = true
    if let onRestore { onRestore(completionHandler) } else { completionHandler(false) }
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
    playbackPaused = !(onSetPlaying?(playing) ?? playing)
    controller.invalidatePlaybackState()
    onChange?()
  }

  func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
    CMTimeRange(start: .zero, duration: .positiveInfinity)
  }

  func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
    playbackPaused
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
    guard newRenderSize.width > 0, newRenderSize.height > 0 else { return }
    onRenderSize?(CGSize(width: CGFloat(newRenderSize.width), height: CGFloat(newRenderSize.height)))
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
    skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
    completionHandler()
  }
}
