/*
 * DV Converter
 * Copyright (C) 2026 DV Converter contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, version 3 only.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See LICENSE.
 */

import AVFoundation
import AppKit
import Combine
import Metal
import SwiftUI
import UniformTypeIdentifiers
import VideoToolbox

/// Chooses the UI language from the user's primary system language.
/// Only a primary language of Simplified Chinese selects Chinese; every other
/// primary language (English, Japanese, Traditional Chinese, and so on) uses English.
private enum AppLanguage {
    static let usesSimplifiedChinese: Bool = {
        let preferred = UserDefaults.standard.stringArray(forKey: "AppleLanguages")
            ?? Locale.preferredLanguages
        guard let primary = preferred.first else { return false }
        let normalized = primary.lowercased().replacingOccurrences(of: "_", with: "-")
        return normalized == "zh-hans" || normalized.hasPrefix("zh-hans-")
            || normalized == "zh-cn" || normalized.hasPrefix("zh-cn-")
    }()

    static let strings: [String: String] = {
        let language = usesSimplifiedChinese ? "zh-Hans" : "en"
        guard let lproj = Bundle.main.path(forResource: language, ofType: "lproj") else { return [:] }
        let url = URL(fileURLWithPath: lproj).appendingPathComponent("Localizable.strings")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = plist as? [String: String]
        else { return [:] }
        return dictionary
    }()
}

/// Resolves a user-facing string from the selected localization table.
/// English is the fallback if a key is missing.
private func localized(_ key: String) -> String {
    AppLanguage.strings[key] ?? key
}

enum OutputDynamicRange: String, CaseIterable, Identifiable {
    case hdr = "HDR"
    case sdr = "SDR"

    var id: String { rawValue }
    var suffix: String { self == .hdr ? "Rec2020_PQ" : "Rec709_SDR" }
    var colorProperties: [String: String] {
        switch self {
        case .hdr:
            [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
            ]
        case .sdr:
            [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        }
    }
}

enum HDRFormat: String, CaseIterable, Identifiable {
    case bt2020 = "BT.2020 PQ"
    case appleLog = "Apple Log"

    var id: String { rawValue }
    var suffix: String { self == .bt2020 ? "Rec2020_PQ" : "AppleLog" }
    var colorProperties: [String: String] {
        switch self {
        case .bt2020:
            [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
            ]
        case .appleLog:
            [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                "LogTransferFunction": "com.apple.rec2020.apple-log",
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
            ]
        }
    }
}

enum OutputFormat: String, CaseIterable, Identifiable {
    case proRes422 = "ProRes 422"
    case proRes422LT = "ProRes 422 LT"
    case hevc10 = "MOV · HEVC 10-bit"

    var id: String { rawValue }
    var suffix: String {
        switch self {
        case .proRes422: "ProRes422"
        case .proRes422LT: "ProRes422LT"
        case .hevc10: "HEVC10"
        }
    }
    var fileExtension: String { "mov" }
}

enum QueueItemStatus: Equatable {
    case pending
    case converting
    case completed
    case failed
}

struct QueueItem: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    var status: QueueItemStatus = .pending
}

private enum AppleLogMetalError: LocalizedError {
    case unavailable
    case kernelFailed

    var errorDescription: String? {
        switch self {
        case .unavailable: return localized("Metal is unavailable on this Mac.")
        case .kernelFailed: return localized("Apple Log color conversion failed.")
        }
    }
}

private let appleLogShaderSource = """
#include <metal_stdlib>
using namespace metal;

constant float HLG_A = 0.17883277f;
constant float HLG_B = 0.28466892f;
constant float HLG_C = 0.55991073f;
constant float HLG_REFERENCE_WHITE = 0.26496256f;
constant float APPLE_LOG_R0 = -0.05641088f;
constant float APPLE_LOG_RT = 0.01f;
constant float APPLE_LOG_SIGMA = 47.28711236f;
constant float APPLE_LOG_BETA = 0.00964052f;
constant float APPLE_LOG_GAMMA = 0.08550479f;
constant float APPLE_LOG_DELTA = 0.69336945f;

inline float hlgInverseOETF(float v) {
    v = clamp(v, 0.0f, 1.0f);
    if (v <= 0.5f) return (v * v) / 3.0f;
    return (exp((v - HLG_C) / HLG_A) + HLG_B) / 12.0f;
}

inline float appleLogEncode(float R) {
    if (R >= APPLE_LOG_RT) return APPLE_LOG_GAMMA * log2(R + APPLE_LOG_BETA) + APPLE_LOG_DELTA;
    if (R >= APPLE_LOG_R0) {
        float d = R - APPLE_LOG_R0;
        return APPLE_LOG_SIGMA * d * d;
    }
    return 0.0f;
}

inline float3 bt2020YCbCrToRGB(float y, float cb, float cr) {
    return float3(y + 1.4746f * cr, y - 0.16455f * cb - 0.57135f * cr, y + 1.8814f * cb);
}

inline float3 bt2020RGBToYCbCr(float3 rgb) {
    float y = 0.2627f * rgb.x + 0.6780f * rgb.y + 0.0593f * rgb.z;
    return float3(y, (rgb.z - y) / 1.8814f, (rgb.x - y) / 1.4746f);
}

inline float decodeY(uint v) { return (float(v) - 64.0f) / 876.0f; }
inline float decodeC(uint v) { return (float(v) - 512.0f) / 896.0f; }
inline uint encodeY(float v) { return uint(clamp(round(v * 876.0f + 64.0f), 0.0f, 1023.0f)); }
inline uint encodeC(float v) { return uint(clamp(round(v * 896.0f + 512.0f), 0.0f, 1023.0f)); }

inline float3 convertPixel(uint yc, uint cbc, uint crc) {
    float3 rgb = bt2020YCbCrToRGB(decodeY(yc), decodeC(cbc), decodeC(crc));
    float3 lin = float3(hlgInverseOETF(rgb.x), hlgInverseOETF(rgb.y), hlgInverseOETF(rgb.z)) / HLG_REFERENCE_WHITE;
    float3 logRGB = float3(appleLogEncode(lin.x), appleLogEncode(lin.y), appleLogEncode(lin.z));
    return bt2020RGBToYCbCr(logRGB);
}

kernel void hlgToAppleLogV210Kernel(
    device const uint* input [[buffer(0)]],
    device uint* output [[buffer(1)]],
    constant uint& width [[buffer(2)]],
    constant uint& height [[buffer(3)]],
    constant uint& inStride [[buffer(4)]],
    constant uint& outStride [[buffer(5)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.y >= height) return;
    if (gid.x * 6u >= width) return;
    device const uint* inRow = (device const uint*)((device const char*)input + gid.y * inStride);
    device uint* outRow = (device uint*)((device char*)output + gid.y * outStride);
    uint4 q = uint4(inRow[gid.x * 4u], inRow[gid.x * 4u + 1u], inRow[gid.x * 4u + 2u], inRow[gid.x * 4u + 3u]);
    uint yy[6] = {q.x >> 10, q.y, q.y >> 20, q.z >> 10, q.w, q.w >> 20};
    uint cb[3] = {q.x, q.y >> 10, q.z >> 20};
    uint cr[3] = {q.x >> 20, q.z, q.w >> 10};
    uint outY[6];
    uint outCb[3];
    uint outCr[3];
    for (int k = 0; k < 3; k++) {
        float3 rgb0 = convertPixel(yy[2 * k] & 1023u, cb[k] & 1023u, cr[k] & 1023u);
        float3 rgb1 = convertPixel(yy[2 * k + 1] & 1023u, cb[k] & 1023u, cr[k] & 1023u);
        outY[2 * k] = encodeY(rgb0.x);
        outY[2 * k + 1] = encodeY(rgb1.x);
        float3 avg = (rgb0 + rgb1) * 0.5f;
        outCb[k] = encodeC(avg.y);
        outCr[k] = encodeC(avg.z);
    }
    device uint* dst = outRow + gid.x * 4u;
    dst[0] = (outCb[0] & 1023u) | ((outY[0] & 1023u) << 10) | ((outCr[0] & 1023u) << 20);
    dst[1] = (outY[1] & 1023u) | ((outCb[1] & 1023u) << 10) | ((outY[2] & 1023u) << 20);
    dst[2] = (outCr[1] & 1023u) | ((outY[3] & 1023u) << 10) | ((outCb[2] & 1023u) << 20);
    dst[3] = (outY[4] & 1023u) | ((outCr[2] & 1023u) << 10) | ((outY[5] & 1023u) << 20);
}
"""

private final class AppleLogMetalConverter: @unchecked Sendable {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue() else {
            throw AppleLogMetalError.unavailable
        }
        let library = try device.makeLibrary(source: appleLogShaderSource, options: nil)
        guard let function = library.makeFunction(name: "hlgToAppleLogV210Kernel") else {
            throw AppleLogMetalError.kernelFailed
        }
        self.device = device
        self.commandQueue = commandQueue
        self.pipeline = try device.makeComputePipelineState(function: function)
    }

    func convert(input: CVPixelBuffer, output: CVPixelBuffer) throws {
        let width = CVPixelBufferGetWidth(input)
        let height = CVPixelBufferGetHeight(input)
        CVPixelBufferLockBaseAddress(input, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(input, .readOnly) }
        CVPixelBufferLockBaseAddress(output, [])
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let inputBase = CVPixelBufferGetBaseAddress(input),
              let outputBase = CVPixelBufferGetBaseAddress(output) else {
            throw AppleLogMetalError.kernelFailed
        }
        let inputStride = CVPixelBufferGetBytesPerRow(input)
        let outputStride = CVPixelBufferGetBytesPerRow(output)
        let inputLength = inputStride * height
        let outputLength = outputStride * height
        guard let inputBuffer = device.makeBuffer(bytes: inputBase, length: inputLength, options: .storageModeShared),
              let outputBuffer = device.makeBuffer(length: outputLength, options: .storageModeShared),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw AppleLogMetalError.kernelFailed
        }
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(inputBuffer, offset: 0, index: 0)
        encoder.setBuffer(outputBuffer, offset: 0, index: 1)
        var w = UInt32(width)
        var h = UInt32(height)
        var inStride = UInt32(inputStride)
        var outStride = UInt32(outputStride)
        encoder.setBytes(&w, length: MemoryLayout<UInt32>.size, index: 2)
        encoder.setBytes(&h, length: MemoryLayout<UInt32>.size, index: 3)
        encoder.setBytes(&inStride, length: MemoryLayout<UInt32>.size, index: 4)
        encoder.setBytes(&outStride, length: MemoryLayout<UInt32>.size, index: 5)
        let groups = (width + 5) / 6
        let threadgroupWidth = min(64, pipeline.maxTotalThreadsPerThreadgroup)
        encoder.dispatchThreads(
            MTLSize(width: groups, height: height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threadgroupWidth, height: 1, depth: 1)
        )
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        if commandBuffer.error != nil {
            throw AppleLogMetalError.kernelFailed
        }
        memcpy(outputBase, outputBuffer.contents(), outputLength)
    }

    static func makeOutputBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferBytesPerRowAlignmentKey as String: 128
        ]
        guard CVPixelBufferCreate(
            nil,
            width,
            height,
            kCVPixelFormatType_422YpCbCr10,
            attributes as CFDictionary,
            &pixelBuffer
        ) == kCVReturnSuccess else {
            return nil
        }
        return pixelBuffer
    }

    static func tagOutput(_ pixelBuffer: CVPixelBuffer) {
        CVBufferSetAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(pixelBuffer, "LogTransferFunction" as CFString, "com.apple.rec2020.apple-log" as CFString, .shouldPropagate)
        CVBufferRemoveAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey)
        CVBufferSetAttachment(pixelBuffer, kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocation_Left, .shouldPropagate)
        CVBufferSetAttachment(pixelBuffer, kCVImageBufferChromaLocationBottomFieldKey, kCVImageBufferChromaLocation_Left, .shouldPropagate)
    }

    static func makeSampleBuffer(from source: CMSampleBuffer, imageBuffer: CVPixelBuffer) -> CMSampleBuffer? {
        var formatDescription: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: nil,
            imageBuffer: imageBuffer,
            formatDescriptionOut: &formatDescription
        ) == noErr, let formatDescription else {
            return nil
        }
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(source)
        let sourceDuration = CMSampleBufferGetDuration(source)
        let durationSeconds = CMTimeGetSeconds(sourceDuration)
        let duration: CMTime = durationSeconds.isFinite && durationSeconds > 0 ? sourceDuration : .invalid
        var timing = CMSampleTimingInfo(
            duration: duration,
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil,
            imageBuffer: imageBuffer,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr else {
            return nil
        }
        return sampleBuffer
    }
}

private final class ConversionStopToken: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    func requestStop() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }
}

@MainActor
private final class ProgressSink: @unchecked Sendable {
    weak var model: ConverterModel?
    let queueIndex: Int
    let total: Int

    init(model: ConverterModel, queueIndex: Int, total: Int) {
        self.model = model
        self.queueIndex = queueIndex
        self.total = total
    }

    nonisolated func report(_ current: Double) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.model?.progress = (Double(self.queueIndex) + current) / Double(max(self.total, 1))
        }
    }
}

@MainActor
final class ConverterModel: ObservableObject {
    @Published var queuedVideos: [QueueItem] = []
    @Published var selectedQueueIDs: Set<UUID> = []
    @Published var outputDirectory: URL?
    @Published var dynamicRange: OutputDynamicRange = .hdr
    @Published var hdrFormat: HDRFormat = .bt2020
    @Published var outputFormat: OutputFormat = .hevc10
    @Published var isConverting = false
    @Published var isStopping = false
    @Published var status = localized("Drag videos here to add them to the queue")
    @Published var progress: Double = 0
    private var conversionStopToken: ConversionStopToken?

    var canConvert: Bool {
        outputDirectory != nil && !isConverting &&
            queuedVideos.contains { $0.status == .pending || $0.status == .failed }
    }

    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !isConverting, !providers.isEmpty else { return false }
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url else { return }
                Task { @MainActor in self?.addInput(url) }
            }
        }
        return true
    }

    func addInput(_ url: URL) {
        guard url.isFileURL, !isConverting else { return }
        guard !queuedVideos.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { return }
        queuedVideos.append(QueueItem(url: url))
        status = String(format: localized("Videos in queue: %d"), queuedVideos.count)
    }

    func chooseInput() {
        let panel = NSOpenPanel()
        panel.title = localized("Add Videos to Queue")
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            for url in panel.urls { addInput(url) }
        }
    }

    func removeVideo(at index: Int) {
        guard queuedVideos.indices.contains(index), !isConverting else { return }
        let removed = queuedVideos.remove(at: index)
        selectedQueueIDs.remove(removed.id)
        status = String(format: localized("Videos in queue: %d"), queuedVideos.count)
    }

    func moveVideo(from source: Int, to destination: Int) {
        guard queuedVideos.indices.contains(source), queuedVideos.indices.contains(destination), !isConverting else { return }
        let item = queuedVideos.remove(at: source)
        queuedVideos.insert(item, at: destination)
    }

    func removeSelectedVideos() {
        guard !isConverting, !selectedQueueIDs.isEmpty else { return }
        queuedVideos.removeAll(where: { selectedQueueIDs.contains($0.id) })
        selectedQueueIDs.removeAll()
        status = String(format: localized("Videos in queue: %d"), queuedVideos.count)
    }

    private func setStatus(_ status: QueueItemStatus, for id: UUID) {
        guard let index = queuedVideos.firstIndex(where: { $0.id == id }) else { return }
        queuedVideos[index].status = status
    }

    func resetQueueStatus(_ ids: Set<UUID>) {
        guard !isConverting, !ids.isEmpty else { return }
        for index in queuedVideos.indices where ids.contains(queuedVideos[index].id) {
            queuedVideos[index].status = .pending
        }
        progress = 0
        status = localized("Queue status reset")
    }

    func clearQueue() {
        guard !isConverting else { return }
        queuedVideos.removeAll()
        selectedQueueIDs.removeAll()
        progress = 0
        status = localized("Drag videos here to add them to the queue")
    }

    func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.title = localized("Choose Output Folder")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            outputDirectory = url
            status = queuedVideos.isEmpty
                ? localized("Output folder selected")
                : String(format: localized("Ready to convert: %d"), queuedVideos.count)
        }
    }

    func convert() {
        guard outputDirectory != nil, canConvert else { return }
        let worklist = queuedVideos.filter { $0.status != .completed }
        guard !worklist.isEmpty else { return }
        for item in worklist {
            setStatus(.pending, for: item.id)
        }
        let token = ConversionStopToken()
        conversionStopToken = token
        isStopping = false
        isConverting = true
        progress = 0
        Task { await runQueue(worklist, stopToken: token) }
    }

    func stop() {
        guard isConverting else { return }
        isStopping = true
        status = localized("Stopping…")
        conversionStopToken?.requestStop()
    }

    private func runQueue(_ worklist: [QueueItem], stopToken: ConversionStopToken) async {
        guard let outputDirectory else {
            isConverting = false
            isStopping = false
            conversionStopToken = nil
            return
        }
        var completed: [URL] = []
        for (index, item) in worklist.enumerated() {
            let input = item.url
            if stopToken.isStopped {
                isConverting = false
                isStopping = false
                conversionStopToken = nil
                status = localized("Conversion stopped")
                return
            }
            progress = Double(index) / Double(max(worklist.count, 1))
            status = String(format: localized("Converting %d/%d: %@"), index + 1, worklist.count, input.lastPathComponent)
            setStatus(.converting, for: item.id)
            let suffix = dynamicRange == .hdr ? hdrFormat.suffix : dynamicRange.suffix
            let output = outputDirectory.appendingPathComponent("\(input.deletingPathExtension().lastPathComponent)_\(suffix)_\(outputFormat.suffix).\(outputFormat.fileExtension)")
            guard !FileManager.default.fileExists(atPath: output.path) else {
                setStatus(.failed, for: item.id)
                isConverting = false
                isStopping = false
                conversionStopToken = nil
                status = String(format: localized("Output already exists; queue stopped at: %@"), output.lastPathComponent)
                return
            }
            let result = await runAVFoundation(input: input, output: output, queueIndex: index, total: worklist.count, format: outputFormat, dynamicRange: dynamicRange, hdrFormat: hdrFormat, stopToken: stopToken)
            if stopToken.isStopped {
                try? FileManager.default.removeItem(at: output)
                setStatus(.pending, for: item.id)
                isConverting = false
                isStopping = false
                conversionStopToken = nil
                status = localized("Conversion stopped")
                return
            }
            guard result.success else {
                try? FileManager.default.removeItem(at: output)
                setStatus(.failed, for: item.id)
                isConverting = false
                isStopping = false
                conversionStopToken = nil
                status = String(format: localized("Queue stopped at %@: %@"), input.lastPathComponent, result.message)
                return
            }
            setStatus(.completed, for: item.id)
            completed.append(output)
        }
        if stopToken.isStopped {
            isConverting = false
            isStopping = false
            conversionStopToken = nil
            status = localized("Conversion stopped")
            return
        }
        progress = 1
        isConverting = false
        isStopping = false
        conversionStopToken = nil
        status = String(format: localized("Conversion complete: %d"), completed.count)
        if !completed.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(completed) }
    }

    private func runAVFoundation(input: URL, output: URL, queueIndex: Int, total: Int, format: OutputFormat, dynamicRange: OutputDynamicRange, hdrFormat: HDRFormat, stopToken: ConversionStopToken) async -> (success: Bool, message: String) {
        do {
            if stopToken.isStopped { return (false, localized("Conversion stopped")) }
            if dynamicRange == .hdr && hdrFormat == .appleLog {
                return await runAppleLog(input: input, output: output, queueIndex: queueIndex, total: total, format: format, stopToken: stopToken)
            }
            let asset = AVURLAsset(url: input)
            let tracks = try await asset.load(.tracks)
            guard let videoTrack = tracks.first(where: { $0.mediaType == .video }) else { throw ConverterError.noVideoTrack }
            let duration = try await asset.load(.duration)
            let naturalSize = try await videoTrack.load(.naturalSize)
            let transform = try await videoTrack.load(.preferredTransform)
            let width = max(2, Int(abs(naturalSize.width).rounded()))
            let height = max(2, Int(abs(naturalSize.height).rounded()))
            let pixelFormat: OSType = format == .hevc10
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                : kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
            let colorProperties = dynamicRange.colorProperties
            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                AVVideoColorPropertiesKey: colorProperties
            ])
            guard reader.canAdd(videoOutput) else { throw ConverterError.readerSetupFailed }
            reader.add(videoOutput)

            let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
            let codec: AVVideoCodecType
            switch format {
            case .proRes422: codec = .proRes422
            case .proRes422LT: codec = .proRes422LT
            case .hevc10: codec = .hevc
            }
            var compression: [String: Any] = [:]
            if format == .hevc10 {
                compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
                compression[AVVideoAverageBitRateKey] = 24_000_000
            }
            var videoSettings: [String: Any] = [
                AVVideoCodecKey: codec,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height
            ]
            if !compression.isEmpty { videoSettings[AVVideoCompressionPropertiesKey] = compression }
            videoSettings[AVVideoColorPropertiesKey] = colorProperties
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.transform = transform
            videoInput.expectsMediaDataInRealTime = false
            guard writer.canAdd(videoInput) else { throw ConverterError.writerSetupFailed }
            writer.add(videoInput)

            let audioTrack = tracks.first(where: { $0.mediaType == .audio })
            var audioOutput: AVAssetReaderTrackOutput?
            var audioInput: AVAssetWriterInput?
            if let audioTrack {
                let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false
                ])
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48_000,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 192_000
                ])
                input.expectsMediaDataInRealTime = false
                if reader.canAdd(output) && writer.canAdd(input) {
                    reader.add(output)
                    writer.add(input)
                    audioOutput = output
                    audioInput = input
                }
            }

            guard writer.startWriting() else { throw writer.error ?? ConverterError.writerSetupFailed }
            guard reader.startReading() else { throw reader.error ?? ConverterError.readerSetupFailed }
            writer.startSession(atSourceTime: .zero)
            let finishedTracks = DispatchGroup()
            finishedTracks.enter()
            let videoQueue = DispatchQueue(label: "DolbyPQConverter.avf.video")
            videoInput.requestMediaDataWhenReady(on: videoQueue) { [weak self] in
                while videoInput.isReadyForMoreMediaData {
                    if stopToken.isStopped {
                        reader.cancelReading()
                        videoInput.markAsFinished()
                        finishedTracks.leave()
                        return
                    }
                    guard let sample = videoOutput.copyNextSampleBuffer() else {
                        videoInput.markAsFinished()
                        finishedTracks.leave()
                        return
                    }
                    if !videoInput.append(sample) {
                        reader.cancelReading()
                        videoInput.markAsFinished()
                        finishedTracks.leave()
                        return
                    }
                    let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                    let totalSeconds = CMTimeGetSeconds(duration)
                    if totalSeconds > 0 {
                        Task { @MainActor [weak self] in
                            self?.progress = (Double(queueIndex) + min(0.999, max(0, seconds / totalSeconds))) / Double(max(total, 1))
                        }
                    }
                }
            }
            if let audioOutput, let audioInput {
                finishedTracks.enter()
                let audioQueue = DispatchQueue(label: "DolbyPQConverter.avf.audio")
                audioInput.requestMediaDataWhenReady(on: audioQueue) {
                    while audioInput.isReadyForMoreMediaData {
                        if stopToken.isStopped {
                            reader.cancelReading()
                            audioInput.markAsFinished()
                            finishedTracks.leave()
                            return
                        }
                        guard let sample = audioOutput.copyNextSampleBuffer() else {
                            audioInput.markAsFinished()
                            finishedTracks.leave()
                            return
                        }
                        if !audioInput.append(sample) {
                            reader.cancelReading()
                            audioInput.markAsFinished()
                            finishedTracks.leave()
                            return
                        }
                    }
                }
            }
            let result: (readerCompleted: Bool, writerCompleted: Bool) = await withCheckedContinuation { continuation in
                finishedTracks.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                    let readerCompleted = reader.status == .completed
                    writer.finishWriting {
                        continuation.resume(returning: (readerCompleted, writer.status == .completed))
                    }
                }
            }
            guard result.readerCompleted else { throw reader.error ?? ConverterError.exportFailed }
            if result.writerCompleted { return (true, localized("Done")) }
            throw writer.error ?? reader.error ?? ConverterError.exportFailed
        } catch {
            return (false, String(format: localized("AVFoundation conversion failed: %@"), error.localizedDescription))
        }
    }

    private func runAppleLog(input: URL, output: URL, queueIndex: Int, total: Int, format: OutputFormat, stopToken: ConversionStopToken) async -> (success: Bool, message: String) {
        do {
            if stopToken.isStopped { return (false, localized("Conversion stopped")) }
            let asset = AVURLAsset(url: input)
            let tracks = try await asset.load(.tracks)
            guard let videoTrack = tracks.first(where: { $0.mediaType == .video }) else { throw ConverterError.noVideoTrack }
            let duration = try await asset.load(.duration)
            let naturalSize = try await videoTrack.load(.naturalSize)
            let transform = try await videoTrack.load(.preferredTransform)
            let width = max(2, Int(abs(naturalSize.width).rounded()))
            let height = max(2, Int(abs(naturalSize.height).rounded()))
            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_422YpCbCr10,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
                ]
            ])
            guard reader.canAdd(videoOutput) else { throw ConverterError.readerSetupFailed }
            reader.add(videoOutput)

            let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
            let codec: AVVideoCodecType
            switch format {
            case .proRes422: codec = .proRes422
            case .proRes422LT: codec = .proRes422LT
            case .hevc10: codec = .hevc
            }
            var videoSettings: [String: Any] = [
                AVVideoCodecKey: codec,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height
            ]
            if format == .hevc10 {
                videoSettings[AVVideoCompressionPropertiesKey] = [
                    AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
                    AVVideoAverageBitRateKey: 24_000_000
                ]
            }
            videoSettings[AVVideoColorPropertiesKey] = HDRFormat.appleLog.colorProperties
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.transform = transform
            videoInput.expectsMediaDataInRealTime = false
            guard writer.canAdd(videoInput) else { throw ConverterError.writerSetupFailed }
            writer.add(videoInput)

            let audioTrack = tracks.first(where: { $0.mediaType == .audio })
            var audioOutput: AVAssetReaderTrackOutput?
            var audioInput: AVAssetWriterInput?
            if let audioTrack {
                let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false
                ])
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48_000,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 192_000
                ])
                input.expectsMediaDataInRealTime = false
                if reader.canAdd(output) && writer.canAdd(input) {
                    reader.add(output)
                    writer.add(input)
                    audioOutput = output
                    audioInput = input
                }
            }

            let converter = try AppleLogMetalConverter()
            guard writer.startWriting() else { throw writer.error ?? ConverterError.writerSetupFailed }
            guard reader.startReading() else { throw reader.error ?? ConverterError.readerSetupFailed }
            writer.startSession(atSourceTime: .zero)
            let finishedTracks = DispatchGroup()
            finishedTracks.enter()
            let videoQueue = DispatchQueue(label: "DolbyPQConverter.applelog.video")
            videoInput.requestMediaDataWhenReady(on: videoQueue) { [weak self] in
                while videoInput.isReadyForMoreMediaData {
                    if stopToken.isStopped {
                        reader.cancelReading()
                        videoInput.markAsFinished()
                        finishedTracks.leave()
                        return
                    }
                    guard let sample = videoOutput.copyNextSampleBuffer() else {
                        videoInput.markAsFinished()
                        finishedTracks.leave()
                        return
                    }
                    guard let inputPixels = CMSampleBufferGetImageBuffer(sample),
                          let outputPixels = AppleLogMetalConverter.makeOutputBuffer(
                            width: CVPixelBufferGetWidth(inputPixels),
                            height: CVPixelBufferGetHeight(inputPixels)
                          ) else {
                        reader.cancelReading()
                        videoInput.markAsFinished()
                        finishedTracks.leave()
                        return
                    }
                    do {
                        try converter.convert(input: inputPixels, output: outputPixels)
                    } catch {
                        reader.cancelReading()
                        videoInput.markAsFinished()
                        finishedTracks.leave()
                        return
                    }
                    AppleLogMetalConverter.tagOutput(outputPixels)
                    guard let convertedSample = AppleLogMetalConverter.makeSampleBuffer(from: sample, imageBuffer: outputPixels),
                          videoInput.append(convertedSample) else {
                        reader.cancelReading()
                        videoInput.markAsFinished()
                        finishedTracks.leave()
                        return
                    }
                    let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                    let totalSeconds = CMTimeGetSeconds(duration)
                    if totalSeconds > 0 {
                        Task { @MainActor [weak self] in
                            self?.progress = (Double(queueIndex) + min(0.999, max(0, seconds / totalSeconds))) / Double(max(total, 1))
                        }
                    }
                }
            }
            if let audioOutput, let audioInput {
                finishedTracks.enter()
                let audioQueue = DispatchQueue(label: "DolbyPQConverter.applelog.audio")
                audioInput.requestMediaDataWhenReady(on: audioQueue) {
                    while audioInput.isReadyForMoreMediaData {
                        if stopToken.isStopped {
                            reader.cancelReading()
                            audioInput.markAsFinished()
                            finishedTracks.leave()
                            return
                        }
                        guard let sample = audioOutput.copyNextSampleBuffer() else {
                            audioInput.markAsFinished()
                            finishedTracks.leave()
                            return
                        }
                        if !audioInput.append(sample) {
                            reader.cancelReading()
                            audioInput.markAsFinished()
                            finishedTracks.leave()
                            return
                        }
                    }
                }
            }
            let result: (readerCompleted: Bool, writerCompleted: Bool) = await withCheckedContinuation { continuation in
                finishedTracks.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                    let readerCompleted = reader.status == .completed
                    writer.finishWriting {
                        continuation.resume(returning: (readerCompleted, writer.status == .completed))
                    }
                }
            }
            guard result.readerCompleted else { throw reader.error ?? ConverterError.exportFailed }
            if result.writerCompleted { return (true, localized("Done")) }
            throw writer.error ?? reader.error ?? ConverterError.exportFailed
        } catch {
            return (false, String(format: localized("AVFoundation conversion failed: %@"), error.localizedDescription))
        }
    }

}

enum ConverterError: LocalizedError {
    case exporterUnavailable
    case noVideoTrack
    case readerSetupFailed
    case writerSetupFailed
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .exporterUnavailable: return localized("The system could not create an AVFoundation export session.")
        case .noVideoTrack: return localized("The file contains no convertible video track.")
        case .readerSetupFailed: return localized("The system could not read this video.")
        case .writerSetupFailed: return localized("The system could not create the output video.")
        case .exportFailed: return localized("Export failed.")
        }
    }
}

private struct RadioOption: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(title)
                    .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ContentView: View {
    @StateObject private var model = ConverterModel()
    @State private var isDropTargeted = false

    @ViewBuilder
    private func queueStatusView(_ status: QueueItemStatus) -> some View {
        Group {
            switch status {
            case .pending:
                Image(systemName: "circle")
                    .foregroundStyle(.secondary)
            case .converting:
                ProgressView()
                    .controlSize(.small)
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .failed:
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
            }
        }
        .frame(width: 16, height: 16)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(localized("Video Queue")).font(.headline)
                    Text(verbatim: "\(model.queuedVideos.count)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(localized("Add Videos…"), action: model.chooseInput)
                        .disabled(model.isConverting)
                }
                RoundedRectangle(cornerRadius: 12)
                    .fill(isDropTargeted ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(isDropTargeted ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: 1)
                    }
                    .overlay {
                        Group {
                            if model.queuedVideos.isEmpty {
                                VStack(spacing: 7) {
                                    Text(localized("Drag videos here"))
                                        .font(.body.weight(.medium))
                                    Text(localized("Drop multiple files to build a conversion queue"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                List(selection: $model.selectedQueueIDs) {
                                    ForEach(Array(model.queuedVideos.enumerated()), id: \.element.id) { index, item in
                                        HStack(spacing: 10) {
                                            queueStatusView(item.status)
                                            Text(item.url.lastPathComponent)
                                                .font(.body)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Spacer(minLength: 4)
                                            Button {
                                                model.moveVideo(from: index, to: index - 1)
                                            } label: {
                                                Image(systemName: "chevron.up")
                                            }
                                            .buttonStyle(.borderless)
                                            .disabled(model.isConverting || index == 0)
                                            Button {
                                                model.moveVideo(from: index, to: index + 1)
                                            } label: {
                                                Image(systemName: "chevron.down")
                                            }
                                            .buttonStyle(.borderless)
                                            .disabled(model.isConverting || index == model.queuedVideos.count - 1)
                                            Button {
                                                model.removeVideo(at: index)
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.borderless)
                                            .disabled(model.isConverting)
                                        }
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 4)
                                        .tag(item.id)
                                        .contextMenu {
                                            Button(localized("Reset Queue Status")) {
                                                let ids: Set<UUID> = model.selectedQueueIDs.contains(item.id) ? model.selectedQueueIDs : [item.id]
                                                model.resetQueueStatus(ids)
                                            }
                                            .disabled(model.isConverting)
                                            Divider()
                                            Button(localized("Clear Queue")) {
                                                model.clearQueue()
                                            }
                                            .disabled(model.isConverting)
                                        }
                                    }
                                }
                                .listStyle(.plain)
                                .scrollContentBackground(.hidden)
                                .onDeleteCommand {
                                    model.removeSelectedVideos()
                                }
                            }
                        }
                    }
                    .frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted, perform: model.acceptDrop)
                    .contextMenu {
                        Button(localized("Reset Queue Status")) {
                            model.resetQueueStatus(model.selectedQueueIDs)
                        }
                        .disabled(model.isConverting || model.selectedQueueIDs.isEmpty)
                        Divider()
                        Button(localized("Clear Queue")) {
                            model.clearQueue()
                        }
                        .disabled(model.isConverting || model.queuedVideos.isEmpty)
                    }
            }

            VStack(alignment: .leading, spacing: 9) {
                Text(localized("Output Dynamic Range")).font(.headline)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        RadioOption(title: "HDR", isSelected: model.dynamicRange == .hdr) {
                            model.dynamicRange = .hdr
                        }
                        .disabled(model.isConverting)

                        Picker(localized("HDR Format"), selection: $model.hdrFormat) {
                            ForEach(HDRFormat.allCases) { format in
                                Text(format.rawValue).tag(format)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 140, alignment: .leading)
                        .disabled(model.isConverting || model.dynamicRange != .hdr)
                    }
                    RadioOption(title: "SDR", isSelected: model.dynamicRange == .sdr) {
                        model.dynamicRange = .sdr
                    }
                    .disabled(model.isConverting)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(localized("Output Format")).font(.headline)
                Picker(localized("Output Format"), selection: $model.outputFormat) {
                    ForEach(OutputFormat.allCases) { format in Text(format.rawValue).tag(format) }
                }
                .pickerStyle(.menu)
                .disabled(model.isConverting)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(localized("Output Folder")).font(.headline)
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                    Text(model.outputDirectory?.path ?? localized("Choose an output folder"))
                        .foregroundStyle(model.outputDirectory == nil ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Button(localized("Choose…"), action: model.chooseOutputDirectory)
                        .disabled(model.isConverting)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            }

            VStack(spacing: 9) {
                ProgressView(value: model.progress)
                    .progressViewStyle(.linear)
                    .opacity(model.isConverting ? 1 : 0)
                HStack {
                    Text(model.status).lineLimit(2).foregroundStyle(.secondary)
                    Spacer()
                    Text(verbatim: "\(Int(model.progress * 100))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .opacity(model.isConverting ? 1 : 0)
                }
                .font(.caption)
                if model.isConverting {
                    Button(action: model.stop) {
                        Label(localized(model.isStopping ? "Stopping…" : "Stop Conversion"), systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(.red)
                    .disabled(model.isStopping)
                } else {
                    Button(action: model.convert) {
                        Label(localized("Start Conversion"), systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!model.canConvert)
                }
            }
        }
        .padding(24)
        .frame(width: 560, height: 620)
    }
}

@main
struct DolbyPQConverterApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}
