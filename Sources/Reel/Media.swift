import AVFoundation
import AppKit

func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 60000) }

struct Movie {
  let asset: AVMutableComposition
  let video: AVMutableVideoComposition
  let mix: AVMutableAudioMix
  let fps: Double

  var sourceSize: CGSize
  var lengths: [UUID: Double]
  var musicLength: Double
  var soundTracks: [UUID: AVAssetTrack]
  var voiceTrack: AVAssetTrack?
  var musicTrack: AVAssetTrack?
  var audioRegions = [UUID: LayerTrack]()
  var layerStarts = [UUID: Double]()
  var musicStart = 0.0

  static func scan(_ files: [URL]) async throws -> ([MediaItem], [String]) {
    var items = [MediaItem]()
    var failed = [String]()
    let manager = FileManager.default
    var sources = [URL]()
    for file in files where file.isFileURL {
      if (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
        let entries = try manager.contentsOfDirectory(
          at: file, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        sources += entries.filter {
          ["mov", "mp4", "m4v", "mp3", "wav", "aac", "m4a", "aif"].contains(
            $0.pathExtension.lowercased())
        }.sorted {
          $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
      } else {
        sources.append(file)
      }
    }
    for file in sources {
      try Task.checkCancellation()
      do {
        items.append(try await MediaItem.read(file))
      } catch { failed.append(file.lastPathComponent) }
    }
    return (items, failed)
  }

  static func assemble(_ cut: Cut, options: ExportOptions? = nil) async throws -> Movie {
    let asset = AVMutableComposition()
    let video = AVMutableVideoComposition()
    let mix = AVMutableAudioMix()
    if cut.clips.isEmpty {
      let size = CGSize(width: 1920, height: 1080)
      video.renderSize = size
      return Movie(
        asset: asset, video: video, mix: mix, fps: 30, sourceSize: size, lengths: [:],
        musicLength: 0, soundTracks: [:])
    }
    guard
      let track = asset.addMutableTrack(
        withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
      let voice = asset.addMutableTrack(
        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
    else { throw Problem("Couldn’t create tracks.") }
    var position = CMTime.zero
    var size = CGSize.zero
    var sourceSize = CGSize.zero
    var voicePresent = false
    var audioRegions = [UUID: LayerTrack]()
    var layerStarts = [UUID: Double]()
    var musicStart = 0.0
    var instructions = [AVMutableVideoCompositionInstruction]()
    var fps = 30.0
    var cache = [URL: AVURLAsset]()
    for c in cut.clips {
      try Task.checkCancellation()
      let source =
        cache[c.url]
        ?? AVURLAsset(url: c.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
      cache[c.url] = source
      guard let src = try await source.loadTracks(withMediaType: .video).first else {
        throw Problem("Can’t find \(c.url.lastPathComponent).")
      }
      let (natural, transform, rate, available) = try await src.load(
        .naturalSize, .preferredTransform, .nominalFrameRate, .timeRange)
      let bounds = CGRect(origin: .zero, size: natural).applying(transform).standardized
      guard bounds.width > 0, bounds.height > 0 else {
        throw Problem("Invalid video dimensions.")
      }
      if size == .zero {
        sourceSize = bounds.size
        size = options?.size(for: bounds.size) ?? ExportOptions.fit(bounds.size, limit: 1920)
        if rate > 0 { fps = min(60, Double(rate)) }
        if let value = options?.fps, value > 0 { fps = Double(value) }
      }
      let start = CMTimeMaximum(seconds(c.start), available.start)
      let end = CMTimeMinimum(seconds(c.start + c.length), available.end)
      guard end > start, abs((end - start).seconds - c.length) < 0.002 else {
        throw Problem("The file no longer matches the timeline.")
      }
      let range = CMTimeRange(start: start, end: end)
      let dest = CMTimeRange(start: position, duration: seconds(c.duration))
      try track.insertTimeRange(range, of: src, at: position)
      track.scaleTimeRange(
        CMTimeRange(start: position, duration: range.duration), toDuration: dest.duration)
      if c.detached != true, let audio = try await source.loadTracks(withMediaType: .audio).first {
        let overlap = CMTimeRangeGetIntersection(
          range, otherRange: try await audio.load(.timeRange))
        if overlap.duration.seconds > 0 {
          let t = position + seconds((overlap.start - start).seconds / c.speed)
          audioRegions[c.id] = LayerTrack(
            url: c.url, video: false, at: t.seconds, muted: c.muted,
            sourceIn: overlap.start.seconds, span: overlap.duration.seconds / c.speed,
            playbackRate: c.speed)
          if !c.muted {
            voicePresent = true
            try voice.insertTimeRange(overlap, of: audio, at: t)
            voice.scaleTimeRange(
              CMTimeRange(start: t, duration: overlap.duration),
              toDuration: seconds(overlap.duration.seconds / c.speed))
          }
        }
      }
      let scale = min(size.width / bounds.width, size.height / bounds.height)
      let offset = CGAffineTransform(
        translationX: size.width / 2 - bounds.midX * scale, y: size.height / 2 - bounds.midY * scale
      )
      let matrix = transform.concatenating(CGAffineTransform(scaleX: scale, y: scale))
        .concatenating(offset)
      let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
      layer.setTransform(matrix, at: position)
      let instruction = AVMutableVideoCompositionInstruction()
      instruction.timeRange = dest
      instruction.layerInstructions = [layer]
      instructions.append(instruction)
      position = dest.end
    }
    var levels = [AVAudioMixInputParameters]()
    var lengths = [UUID: Double]()
    var musicLength = 0.0
    var musicTrack: AVAssetTrack?
    var soundTracks = [UUID: AVAssetTrack]()
    if let url = cut.music,
      let music = asset.addMutableTrack(
        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
    {
      let item = AVURLAsset(url: url)
      guard let audio = try await item.loadTracks(withMediaType: .audio).first else {
        throw Problem("Couldn’t load the music.")
      }
      let range = try await audio.load(.timeRange)
      musicStart = range.start.seconds
      try music.insertTimeRange(
        CMTimeRange(start: range.start, duration: CMTimeMinimum(range.duration, position)),
        of: audio, at: .zero)
      let volume = AVMutableAudioMixInputParameters(track: music)
      volume.setVolume(Float(cut.gain), at: .zero)
      levels.append(volume)
      musicLength = min(range.duration.seconds, position.seconds)
      musicTrack = music
    }
    for layer in cut.layers {
      try Task.checkCancellation()
      let at = seconds(layer.at)
      guard at < position else { continue }
      let item = AVURLAsset(
        url: layer.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
      let src = try await item.loadTracks(withMediaType: layer.video ? .video : .audio).first
      guard let src else { throw Problem("Can’t find " + layer.url.lastPathComponent) }
      let available = try await src.load(.timeRange)
      let start = CMTimeMaximum(available.start, seconds(layer.sourceIn ?? available.start.seconds))
      let speed = layer.playbackRate ?? 1
      let length = min(
        (available.end - start).seconds / speed, (position - at).seconds, layer.span ?? .infinity)
      guard length > 0.00001 else { continue }
      let span = seconds(length)
      let sourceRange = CMTimeRange(
        start: start, duration: CMTimeMinimum(available.end - start, seconds(length * speed)))
      lengths[layer.id] = span.seconds
      layerStarts[layer.id] = start.seconds
      if layer.video && !layer.hidden {
        guard
          let extra = asset.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Problem("Couldn’t create a video track.") }
        try extra.insertTimeRange(sourceRange, of: src, at: at)
        if sourceRange.duration != span {
          extra.scaleTimeRange(
            CMTimeRange(start: at, duration: sourceRange.duration), toDuration: span)
        }
        let (natural, transform) = try await src.load(.naturalSize, .preferredTransform)
        let rect = CGRect(origin: .zero, size: natural).applying(transform).standardized
        let scale = min(size.width / rect.width, size.height / rect.height)
        let matrix = transform.concatenating(CGAffineTransform(scaleX: scale, y: scale))
          .concatenating(
            CGAffineTransform(
              translationX: size.width / 2 - rect.midX * scale,
              y: size.height / 2 - rect.midY * scale))
        let top = AVMutableVideoCompositionLayerInstruction(assetTrack: extra)
        top.setTransform(matrix, at: .zero)
        // Each instruction includes only the video layers visible in its interval.
        let end = at + span
        instructions = instructions.flatMap { base -> [AVMutableVideoCompositionInstruction] in
          let r = base.timeRange
          if r.end <= at || r.start >= end { return [base] }
          let points = [r.start, at, end, r.end].filter { $0 >= r.start && $0 <= r.end }
          return zip(points, points.dropFirst()).compactMap { a, b in
            guard a < b else { return nil }
            let part = AVMutableVideoCompositionInstruction()
            part.timeRange = CMTimeRange(start: a, end: b)
            var list = base.layerInstructions
            if a >= at && a < end { list.insert(top, at: 0) }
            part.layerInstructions = list
            return part
          }
        }
      }
      if layer.detached != true, let audio = try await item.loadTracks(withMediaType: .audio).first
      {
        let range = CMTimeRangeGetIntersection(
          sourceRange, otherRange: try await audio.load(.timeRange))
        guard range.duration.seconds > 0 else { continue }
        let audioAt = at + seconds((range.start - start).seconds / speed)
        let audioDuration = seconds(range.duration.seconds / speed)
        if layer.video {
          audioRegions[layer.id] = LayerTrack(
            url: layer.url, video: false, at: audioAt.seconds, gain: layer.gain, muted: layer.muted,
            sourceIn: range.start.seconds, span: audioDuration.seconds, playbackRate: speed)
        }
        guard !layer.muted else { continue }
        guard
          let extra = asset.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Problem("Couldn’t create an audio track.") }
        try extra.insertTimeRange(range, of: audio, at: audioAt)
        if range.duration != audioDuration {
          extra.scaleTimeRange(
            CMTimeRange(start: audioAt, duration: range.duration), toDuration: audioDuration)
        }
        let volume = AVMutableAudioMixInputParameters(track: extra)
        volume.setVolume(Float(layer.gain), at: .zero)
        levels.append(volume)
        soundTracks[layer.id] = extra
      }
    }
    if !voicePresent { asset.removeTrack(voice) }
    mix.inputParameters = levels
    video.instructions = instructions
    video.renderSize = size
    video.frameDuration = seconds(1 / fps)
    video.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
    return Movie(
      asset: asset, video: video, mix: mix, fps: fps, sourceSize: sourceSize, lengths: lengths,
      musicLength: musicLength, soundTracks: soundTracks, voiceTrack: voicePresent ? voice : nil,
      musicTrack: musicTrack, audioRegions: audioRegions, layerStarts: layerStarts,
      musicStart: musicStart)
  }

  func playerItem() -> AVPlayerItem {
    let item = AVPlayerItem(asset: asset)
    item.videoComposition = video
    item.audioMix = mix
    item.audioTimePitchAlgorithm = .timeDomain
    return item
  }
  func image(at t: Double, width: Int) async throws -> CGImage {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.videoComposition = video
    generator.maximumSize = CGSize(width: width, height: width)
    generator.requestedTimeToleranceBefore = video.frameDuration
    generator.requestedTimeToleranceAfter = .zero
    return try await generator.image(at: seconds(t)).image
  }
  func export(
    to url: URL, small: Bool = false, options: ExportOptions = .init(),
    progress: (@MainActor @Sendable (Float) -> Void)? = nil
  ) async throws {
    guard
      let exporter = AVAssetExportSession(
        asset: asset,
        presetName: small
          ? AVAssetExportPreset1280x720
          : (options.hevc
            ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality))
    else { throw Problem("Can’t export in this format.") }
    exporter.videoComposition = video
    if !mix.inputParameters.isEmpty { exporter.audioMix = mix }
    exporter.audioTimePitchAlgorithm = .timeDomain
    exporter.shouldOptimizeForNetworkUse = true
    let updates = Task {
      if let progress {
        for await state in exporter.states(updateInterval: 0.25) {
          if case .exporting(let value) = state { await progress(Float(value.fractionCompleted)) }
        }
      }
    }
    defer { updates.cancel() }
    try await exporter.export(to: url, as: options.mov ? .mov : .mp4)
  }
}
