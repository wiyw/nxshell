import AppKit
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import ScreenCaptureKit

@MainActor
public final class CaptureManager: ObservableObject {
    @Published public private(set) var rolling = false
    @Published public private(set) var lastCapture: MediaItem?
    @Published public var lastError: String?

    private let media: MediaLibrary
    private var stream: SCStream?
    private var engine: RollingCaptureEngine?
    private var rollingTitleID: String?

    public init(media: MediaLibrary) {
        self.media = media
    }

    public func startRolling(titleID: String) async {
        guard !rolling else { return }
        do {
            let content = try await SCShareableContent.current
            guard let display = display(from: content) else { return }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let configuration = SCStreamConfiguration()
            configuration.width = 1280
            configuration.height = 720
            configuration.scalesToFit = true
            configuration.preservesAspectRatio = true
            configuration.showsCursor = false
            configuration.capturesAudio = false
            configuration.queueDepth = 6
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            let engine = RollingCaptureEngine(width: 1280, height: 720)
            let stream = SCStream(filter: filter, configuration: configuration, delegate: engine)
            try stream.addStreamOutput(engine, type: .screen, sampleHandlerQueue: engine.queue)
            try await stream.startCapture()
            self.stream = stream
            self.engine = engine
            rollingTitleID = titleID
            rolling = true
            lastError = nil
        } catch {
            lastError = Self.captureError(error)
            rolling = false
        }
    }

    public func stopRolling() async {
        guard rolling || engine != nil else { return }
        if let stream {
            try? await stream.stopCapture()
        }
        engine?.stop()
        stream = nil
        engine = nil
        rollingTitleID = nil
        rolling = false
    }

    @discardableResult
    public func screenshot(titleID: String?) async -> MediaItem? {
        do {
            let content = try await SCShareableContent.current
            guard let display = display(from: content) else {
                lastError = "No display is available to capture."
                return nil
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let configuration = SCStreamConfiguration()
            configuration.width = CGDisplayPixelsWide(display.displayID)
            configuration.height = CGDisplayPixelsHigh(display.displayID)
            configuration.showsCursor = false
            configuration.capturesAudio = false
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            let rep = NSBitmapImageRep(cgImage: image)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                lastError = "Could not encode the screenshot."
                return nil
            }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("nxshell-shot-\(UUID().uuidString).png")
            try png.write(to: temp, options: .atomic)
            defer { try? FileManager.default.removeItem(at: temp) }
            let item = try media.add(temp, kind: .screenshot, titleID: titleID)
            lastCapture = item
            lastError = nil
            return item
        } catch {
            lastError = Self.captureError(error)
            return nil
        }
    }

    @discardableResult
    public func saveClip() async -> MediaItem? {
        guard let engine, rolling else {
            lastError = "No rolling clip buffer is running. Start a game first."
            return nil
        }
        do {
            let segments = await engine.recentSegments(count: 6)
            guard !segments.isEmpty else {
                lastError = "The clip buffer has no complete video yet."
                return nil
            }
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("nxshell-clip-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: target) }
            try await Self.export(segments: segments, to: target)
            let item = try media.add(target, kind: .clip, titleID: rollingTitleID)
            lastCapture = item
            lastError = nil
            return item
        } catch {
            lastError = "Could not save the clip: \(error.localizedDescription)"
            return nil
        }
    }

    private func display(from content: SCShareableContent) -> SCDisplay? {
        let main = CGMainDisplayID()
        return content.displays.first { $0.displayID == main } ?? content.displays.first
    }

    private static func export(segments: [URL], to target: URL) async throws {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "nxshell", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not make a video track."])
        }
        var cursor = CMTime.zero
        for url in segments {
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTracks(withMediaType: .video).first else { continue }
            let duration = try await asset.load(.duration)
            guard duration > .zero else { continue }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source, at: cursor)
            cursor = CMTimeAdd(cursor, duration)
        }
        guard cursor > .zero else {
            throw NSError(domain: "nxshell", code: 2, userInfo: [NSLocalizedDescriptionKey: "The clip segments are empty."])
        }
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw NSError(domain: "nxshell", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not make an export session."])
        }
        try await export.export(to: target, as: .mp4)
    }

    private static func captureError(_ error: Error) -> String {
        if let scError = error as? SCStreamError, scError.code == .userDeclined {
            return "Screen Recording permission is needed in System Settings > Privacy & Security."
        }
        return "Capture failed: \(error.localizedDescription)"
    }
}

private final class RollingCaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "nxshell.capture.rolling", qos: .utility)
    private let width: Int
    private let height: Int
    private let segmentDuration: Double = 5
    private let keepSegments = 8
    private let folder: URL
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var segmentStart: CMTime?
    private var segmentIndex = 0
    private var segments: [URL] = []
    private var stopped = false

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("nxshell-rolling-\(UUID().uuidString)", isDirectory: true)
        super.init()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !stopped, CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid else { return }
        if writer == nil {
            startSegment(at: pts)
        }
        if let start = segmentStart, CMTimeGetSeconds(CMTimeSubtract(pts, start)) >= segmentDuration {
            rotate()
            startSegment(at: pts)
        }
        guard let input, input.isReadyForMoreMediaData else { return }
        input.append(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        stopped = true
    }

    func recentSegments(count: Int) async -> [URL] {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: Array(self.segments.suffix(count)))
            }
        }
    }

    func stop() {
        queue.async {
            self.stopped = true
            self.finishCurrent(wait: true)
            try? FileManager.default.removeItem(at: self.folder)
            self.segments = []
        }
    }

    private func startSegment(at time: CMTime) {
        let url = folder.appendingPathComponent(String(format: "segment-%05d.mp4", segmentIndex))
        segmentIndex += 1
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 8_000_000,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { return }
            writer.add(input)
            guard writer.startWriting() else { return }
            writer.startSession(atSourceTime: time)
            self.writer = writer
            self.input = input
            segmentStart = time
        } catch {
            writer = nil
            input = nil
            segmentStart = nil
        }
    }

    private func rotate() {
        finishCurrent(wait: false)
    }

    private func finishCurrent(wait: Bool) {
        guard let writer, let input else { return }
        input.markAsFinished()
        let url = writer.outputURL
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            if wait {
                semaphore.signal()
            } else {
                self.queue.async {
                    self.complete(writer, url: url)
                }
            }
        }
        self.writer = nil
        self.input = nil
        segmentStart = nil
        if wait {
            _ = semaphore.wait(timeout: .now() + 5)
            complete(writer, url: url)
        }
    }

    private func complete(_ writer: AVAssetWriter, url: URL) {
        if writer.status == .completed {
            segments.append(url)
            prune()
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func prune() {
        while segments.count > keepSegments {
            let old = segments.removeFirst()
            try? FileManager.default.removeItem(at: old)
        }
    }
}
