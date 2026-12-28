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

enum OutputFormat: String, CaseIterable, Identifiable {
    case proRes422 = "ProRes 422"
    case proRes422LT = "ProRes 422 LT"
    case hevc10 = "MP4 · HEVC 10-bit"

    var id: String { rawValue }
    var suffix: String {
        switch self {
        case .proRes422: "ProRes422"
        case .proRes422LT: "ProRes422LT"
        case .hevc10: "HEVC10"
        }
    }
    var fileExtension: String { self == .hevc10 ? "mp4" : "mov" }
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
    @Published var queuedVideos: [URL] = []
    @Published var outputDirectory: URL?
    @Published var dynamicRange: OutputDynamicRange = .hdr
    @Published var outputFormat: OutputFormat = .hevc10
    @Published var isConverting = false
    @Published var status = localized("Drag videos here to add them to the queue")
    @Published var progress: Double = 0

    var canConvert: Bool {
        !queuedVideos.isEmpty && outputDirectory != nil && !isConverting
    }

    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url else { return }
                Task { @MainActor in self?.addInput(url) }
            }
        }
        return true
    }

    func addInput(_ url: URL) {
        guard url.isFileURL else { return }
        guard !queuedVideos.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) else { return }
        queuedVideos.append(url)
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
        queuedVideos.remove(at: index)
        status = String(format: localized("Videos in queue: %d"), queuedVideos.count)
    }

    func moveVideo(from source: Int, to destination: Int) {
        guard queuedVideos.indices.contains(source), queuedVideos.indices.contains(destination), !isConverting else { return }
        let item = queuedVideos.remove(at: source)
        queuedVideos.insert(item, at: destination)
    }

    func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.title = localized("Choose Output Folder")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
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
        let worklist = queuedVideos
        isConverting = true
        progress = 0
        Task { await runQueue(worklist) }
    }

    private func runQueue(_ worklist: [URL]) async {
        guard let outputDirectory else { isConverting = false; return }
        var completed: [URL] = []
        for (index, input) in worklist.enumerated() {
            progress = Double(index) / Double(max(worklist.count, 1))
            status = String(format: localized("Converting %d/%d: %@"), index + 1, worklist.count, input.lastPathComponent)
            let output = outputDirectory.appendingPathComponent("\(input.deletingPathExtension().lastPathComponent)_\(dynamicRange.suffix)_\(outputFormat.suffix).\(outputFormat.fileExtension)")
            guard !FileManager.default.fileExists(atPath: output.path) else {
                isConverting = false
                status = String(format: localized("Output already exists; queue stopped at: %@"), output.lastPathComponent)
                return
            }
            let result = await runAVFoundation(input: input, output: output, queueIndex: index, total: worklist.count, format: outputFormat, dynamicRange: dynamicRange)
            guard result.success else {
                try? FileManager.default.removeItem(at: output)
                isConverting = false
                status = String(format: localized("Queue stopped at %@: %@"), input.lastPathComponent, result.message)
                return
            }
            queuedVideos.removeAll(where: { $0.standardizedFileURL == input.standardizedFileURL })
            completed.append(output)
        }
        progress = 1
        isConverting = false
        status = String(format: localized("Conversion complete: %d"), completed.count)
        if !completed.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(completed) }
    }

    private func runAVFoundation(input: URL, output: URL, queueIndex: Int, total: Int, format: OutputFormat, dynamicRange: OutputDynamicRange) async -> (success: Bool, message: String) {
        do {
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

            let writer = try AVAssetWriter(outputURL: output, fileType: format == .hevc10 ? .mp4 : .mov)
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

struct ContentView: View {
    @StateObject private var model = ConverterModel()
    @State private var isDropTargeted = false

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
                                ScrollView {
                                    LazyVStack(spacing: 0) {
                                        ForEach(Array(model.queuedVideos.enumerated()), id: \.element) { index, url in
                                            HStack(spacing: 10) {
                                                Text(url.lastPathComponent)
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
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            if index < model.queuedVideos.count - 1 {
                                                Divider().padding(.leading, 12)
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                    .frame(height: 170)
                    .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted, perform: model.acceptDrop)
            }

            VStack(alignment: .leading, spacing: 9) {
                Text(localized("Output Dynamic Range")).font(.headline)
                Picker(selection: $model.dynamicRange) {
                    ForEach(OutputDynamicRange.allCases) { range in Text(range.rawValue).tag(range) }
                } label: { EmptyView() }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(model.isConverting)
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
                if model.isConverting {
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                    HStack {
                        Text(model.status).lineLimit(2).foregroundStyle(.secondary)
                        Spacer()
                        Text(verbatim: "\(Int(model.progress * 100))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                } else {
                    Text(model.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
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
