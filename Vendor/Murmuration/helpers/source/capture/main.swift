// Takes this Mac's screen, or a test picture, and writes it as H.264 to its output, for the program that sends it.
//
//   tg-mirror-capture <width> <height> <pictures a second> <Mbit/s> [--test] [--screen=<number>]
//
// Each picture, all numbers big-endian: u32 bytes of the picture, u32 bytes of its parameters (0: no key picture), u64 its
// age in microseconds; then the picture, then the parameters, both with 00 00 00 01 in front of each part.
// The end of its input ends it.

import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import VideoToolbox

func fail(_ why: String) -> Never {
    FileHandle.standardError.write(Data("\(why)\n".utf8))
    exit(1)
}

struct Wish {
    let width: Int
    let height: Int
    let rate: Int
    let megabits: Int
    let isTest: Bool
    let screen: CGDirectDisplayID?

    init(_ words: [String]) {
        let numbers = words.filter { !$0.hasPrefix("--") }.compactMap { Int($0) }
        guard numbers.count == 4, numbers.allSatisfy({ $0 > 0 }) else {
            fail("tg-mirror-capture <width> <height> <fps> <Mbit/s> [--test]")
        }
        (width, height, rate, megabits) = (numbers[0], numbers[1], numbers[2], numbers[3])
        isTest = words.contains("--test")
        screen = words.first { $0.hasPrefix("--screen=") }.flatMap { CGDirectDisplayID($0.dropFirst(9)) }
    }
}

/// Writes in order on a queue of its own. With too many waiting the next picture is not even encoded.
final class Output: @unchecked Sendable {
    private let queue = DispatchQueue(label: "output", qos: .userInteractive)
    private let lock = NSLock()
    private var waiting = 0
    static let most = 2

    var isBehind: Bool { lock.withLock { waiting >= Output.most } }

    func write(_ picture: Data, _ parameters: Data, age: UInt64) {
        var all = Data(capacity: 16 + picture.count + parameters.count)
        for number in [UInt32(picture.count), UInt32(parameters.count)] {
            withUnsafeBytes(of: number.bigEndian) { all.append(contentsOf: $0) }
        }
        withUnsafeBytes(of: age.bigEndian) { all.append(contentsOf: $0) }
        all.append(picture)
        all.append(parameters)
        let whole = all
        lock.withLock { waiting += 1 }
        queue.async { [self] in
            whole.withUnsafeBytes { bytes in
                var at = 0
                while at < bytes.count {
                    let done = Foundation.write(1, bytes.baseAddress! + at, bytes.count - at)
                    if done < 0 && errno == EINTR { continue }
                    // nobody reads any more
                    if done <= 0 { exit(0) }
                    at += done
                }
            }
            lock.withLock { waiting -= 1 }
        }
    }
}

final class Encoder: @unchecked Sendable {
    private let session: VTCompressionSession
    private let output: Output
    private let lock = NSLock()
    private var wantsKey = true
    private static let mark = Data([0, 0, 0, 1])

    init(_ wish: Wish, _ output: Output) {
        self.output = output
        let hardware = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
            kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true,
        ] as CFDictionary
        var made: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(wish.width), height: Int32(wish.height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: hardware, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &made)
        guard status == noErr, let made else { fail("Video encoder not available (\(status))") }
        session = made
        let wanted: [(CFString, Any)] = [
            (kVTCompressionPropertyKey_RealTime, true),
            (kVTCompressionPropertyKey_AllowFrameReordering, false),
            (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel),
            (kVTCompressionPropertyKey_AverageBitRate, wish.megabits * 1_000_000),
            (kVTCompressionPropertyKey_ExpectedFrameRate, wish.rate),
            (kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 5),
            (kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2),
            (kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2),
            (kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2),
        ]
        for (key, value) in wanted {
            let status = VTSessionSetProperty(made, key: key, value: value as CFTypeRef)
            if status != noErr { FileHandle.standardError.write(Data("Encoder setting not supported: \(key) (\(status))\n".utf8)) }
        }
        VTCompressionSessionPrepareToEncodeFrames(made)
    }

    func wantKey() { lock.withLock { wantsKey = true } }

    func encode(_ picture: CVPixelBuffer, at time: CMTime) {
        if output.isBehind { return }
        let isKey = lock.withLock { () -> Bool in
            defer { wantsKey = false }
            return wantsKey
        }
        let options = isKey ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        VTCompressionSessionEncodeFrame(
            session, imageBuffer: picture, presentationTimeStamp: time, duration: .invalid, frameProperties: options,
            infoFlagsOut: nil
        ) { [self] status, flags, sample in
            // left out by the encoder itself, to send less: the next ones do not lean on it
            if flags.contains(.frameDropped) { return }
            guard status == noErr, let sample else {
                // the next ones may lean on the one that is missing
                wantKey()
                return
            }
            send(sample)
        }
    }

    private func send(_ sample: CMSampleBuffer) {
        guard let block = CMSampleBufferGetDataBuffer(sample), let whole = try? block.dataBytes() else { return wantKey() }
        let all = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let isKey = !(all?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        let age = CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()) - CMSampleBufferGetPresentationTimeStamp(sample))
        output.write(Self.marked(whole), isKey ? Self.parameters(sample) : Data(), age: UInt64(max(0, age) * 1_000_000))
    }

    /// The encoder puts the length in front of each part, everybody else wants a mark there. Only the picture's own parts.
    private static func marked(_ from: Data) -> Data {
        var out = Data(capacity: from.count + 16)
        var at = from.startIndex
        while at + 4 < from.endIndex {
            let long = from[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            let part = from[(at + 4)...].prefix(long)
            if let first = part.first, [1, 5].contains(first & 31) {
                out.append(mark)
                out.append(part)
            }
            at += 4 + long
        }
        return out
    }

    private static func parameters(_ sample: CMSampleBuffer) -> Data {
        guard let format = CMSampleBufferGetFormatDescription(sample) else { return Data() }
        var out = Data()
        for at in 0..<2 {
            var bytes: UnsafePointer<UInt8>?
            var count = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format, parameterSetIndex: at, parameterSetPointerOut: &bytes, parameterSetSizeOut: &count,
                parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            guard status == noErr, let bytes else { return Data() }
            out.append(mark)
            out.append(bytes, count: count)
        }
        return out
    }
}

/// The screen gives a picture only when something has changed. The last one is sent again now and then: a still page gets
/// sharp, and the goggles know that we are there.
final class Pictures: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let encoder: Encoder
    let queue = DispatchQueue(label: "pictures", qos: .userInteractive)
    private var last: CVPixelBuffer?
    private var lastAt = CMTime.zero
    private var timer: DispatchSourceTimer?
    private static let again = 0.2

    init(_ encoder: Encoder) { self.encoder = encoder }

    func begin() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.again, repeating: Self.again)
        timer.setEventHandler { [self] in
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            if let last, CMTimeGetSeconds(now - lastAt) >= Self.again { take(last, at: now) }
        }
        timer.resume()
        self.timer = timer
    }

    func take(_ picture: CVPixelBuffer, at time: CMTime) {
        // times only go up
        guard time > lastAt else { return }
        last = picture
        lastAt = time
        encoder.encode(picture, at: time)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let picture = CMSampleBufferGetImageBuffer(sample) else { return }
        let all = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        guard let status = all?.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue else { return }
        take(picture, at: CMSampleBufferGetPresentationTimeStamp(sample))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        fail("Screen capture interrupted: \(error.localizedDescription)")
    }
}

func captureScreen(_ wish: Wish, _ pictures: Pictures) async throws -> SCStream {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    let wanted = wish.screen ?? CGMainDisplayID()
    // never another one than was asked for
    guard let display = content.displays.first(where: { $0.displayID == wanted }) else {
        fail("Selected screen not connected")
    }
    let settings = SCStreamConfiguration()
    settings.width = wish.width
    settings.height = wish.height
    settings.scalesToFit = true
    settings.preservesAspectRatio = true
    settings.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(wish.rate))
    settings.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    settings.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
    settings.queueDepth = 4
    settings.showsCursor = true
    let filter = SCContentFilter(display: display, excludingWindows: [])
    let stream = SCStream(filter: filter, configuration: settings, delegate: pictures)
    try stream.addStreamOutput(pictures, type: .screen, sampleHandlerQueue: pictures.queue)
    try await stream.startCapture()
    return stream
}

/// Grey steps, and a bar that goes across once in 2 s. In the middle some noise, so that there is something to send.
func testPicture(_ wish: Wish, _ number: Int) -> CVPixelBuffer? {
    var made: CVPixelBuffer?
    let shared = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
    CVPixelBufferCreate(nil, wish.width, wish.height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, shared, &made)
    guard let made else { return nil }
    CVPixelBufferLockBaseAddress(made, [])
    defer { CVPixelBufferUnlockBaseAddress(made, []) }
    let bar = number * wish.width / (2 * wish.rate) % wish.width
    let steps = 16
    for plane in 0..<2 {
        let rows = CVPixelBufferGetHeightOfPlane(made, plane)
        let wide = CVPixelBufferGetBytesPerRowOfPlane(made, plane)
        guard let base = CVPixelBufferGetBaseAddressOfPlane(made, plane) else { return nil }
        for row in 0..<rows {
            let line = base + row * wide
            if plane == 1 {
                memset(line, 128, wide)
                continue
            }
            for step in 0..<steps {
                memset(line + step * wish.width / steps, Int32(40 + 10 * step), wish.width / steps)
            }
            if row > rows / 3 && row <= rows / 3 + wish.megabits { arc4random_buf(line, wish.width) }
            memset(line + bar, 235, min(40, wish.width - bar))
        }
    }
    return made
}

let wish = Wish(Array(CommandLine.arguments.dropFirst()))
signal(SIGPIPE, SIG_IGN)
let output = Output()
let encoder = Encoder(wish, output)
let pictures = Pictures(encoder)

Thread.detachNewThread {
    var byte: UInt8 = 0
    while read(0, &byte, 1) > 0 {}
    exit(0)
}

var stream: SCStream?
var ticks: DispatchSourceTimer?
if wish.isTest {
    var number = 0
    let timer = DispatchSource.makeTimerSource(flags: .strict, queue: pictures.queue)
    timer.schedule(deadline: .now(), repeating: 1.0 / Double(wish.rate), leeway: .milliseconds(1))
    timer.setEventHandler {
        number += 1
        if let picture = testPicture(wish, number) { pictures.take(picture, at: CMClockGetTime(CMClockGetHostTimeClock())) }
    }
    timer.resume()
    ticks = timer
} else {
    // the first time macOS asks the user, for the app that this runs in
    guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
        fail("""
            macOS wants your yes before this may see the screen: allow the app that you typed the command in (System Settings, \
            Privacy & Security, Screen & System Audio Recording), start that app again, then this.
            """)
    }
    do { stream = try await captureScreen(wish, pictures) } catch { fail("Screen capture failed: \(error.localizedDescription)") }
    pictures.begin()
}
while true { try await Task.sleep(for: .seconds(3600)) }
