import Core
import Foundation

private struct Probe: Decodable {
  struct Track: Decodable {
    let codec_name: String?, codec_type: String, width: Int?, height: Int?, duration: String?,
      start_time: String?
    var seconds: Double? { duration.flatMap(Double.init) }
  }
  struct Container: Decodable { let format_name: String, duration: String? }
  let streams: [Track], format: Container
  var video: Track? { streams.first { $0.codec_type == "video" } }
  var audio: Track? { streams.first { $0.codec_type == "audio" } }
  var seconds: Double { Double(format.duration ?? "") ?? 0 }
  init(_ url: URL) throws {
    let fields =
      "stream=codec_name,codec_type,width,height,duration,start_time:format=format_name,duration"
    let data = try tool(
      "ffprobe", ["-v", "error"] + allowed + ["-show_entries", fields, "-of", "json", url.path])
    self = try JSONDecoder().decode(Self.self, from: data)
    let kind = format.format_name.components(separatedBy: ",")[0]
    try check(
      ["mov", "wav", "aiff", "flac", "mp3", "gif"].contains(kind) && seconds.isFinite && seconds > 0
        && seconds <= 14400 && streams.count <= 32,
      "Use a local supported audio or video clip up to four hours.")
    if let v = video {
      let w = v.width ?? 0
      let h = v.height ?? 0
      try check(
        w > 0 && h > 0 && w <= 33_200_000 / h && max(w, h) <= 8192,
        "Video exceeds the 8K input limit.")
    }
  }
}
private let allowed = [
  "-protocol_whitelist", "file", "-format_whitelist", "mov,wav,aiff,flac,mp3,gif",
]
private let base = [
  "-v", "error", "-nostdin", "-n", "-filter_complex_threads", "1", "-filter_threads", "1",
]
private struct Segment {
  let index: Int, start: Double, length: Double, info: Probe
}
private func decimal(_ value: Double) -> String {
  String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
}

extension Job {
  mutating func media() throws {
    try check(
      (0.5...2).contains(o.speed) && (0...14400).contains(o.start) && (0...14400).contains(o.end)
        && (0...14400).contains(o.split), "Check the trim, split and speed values.")
    let video = o.recipe != .audio
    let single = o.recipe == .frame
    let format = o.recipe == .gif ? "gif" : single ? "png" : o.format.lowercased()
    let encoders = String(
      decoding: try tool("ffmpeg", ["-hide_banner", "-encoders"]), as: UTF8.self)
    let codecs = ["m4a": "aac", "wav": "pcm_s16le", "aiff": "pcm_s16be", "flac": "flac"]
    guard video ? ["mp4", "mov", "png", "gif"].contains(format) : codecs[format] != nil
    else { throw Problem("Unsupported container.") }
    let videoCodec = format == "gif" || single ? format : "libx264"
    let audioCodec = codecs[format] ?? "aac"
    let infos = try sources.map(Probe.init)
    let audio =
      !video || (!single && format != "gif" && !o.mute && infos.contains { $0.audio != nil })
    if o.join && audio && !infos.allSatisfy({ $0.audio != nil }) {
      throw Problem("Some files lack audio. Choose Mute before joining.")
    }
    try check(
      o.remux
        || ((!video || encoders.contains(videoCodec)) && (!audio || encoders.contains(audioCodec))),
      "A required encoder is missing in this FFmpeg build.")
    try check(
      !o.remux
        || (!o.join && !single && format != "gif" && o.crop == "Original" && o.speed == 1
          && o.split == 0 && o.end == 0 && o.start == 0 && o.kb == 0 && o.recipe != .proxy),
      "Remux keeps the original tracks. Turn off trimming, crop, speed, join and the size limit.")
    try check(!o.join || (!single && o.split == 0), "Join and split are separate operations.")
    var segments = [Segment]()
    for (i, info) in infos.enumerated() {
      try check(video ? info.video != nil : info.audio != nil, "An input lacks the required track.")
      let end = o.end == 0 ? info.seconds : o.end
      try check(
        o.start < end && end <= info.seconds + 0.02, "Trim outside a clip. Use 0 for the full end.")
      var t = o.start
      while t < end - 0.001 {
        let length = o.split > 0 ? min(o.split, end - t) : end - t
        try check(
          segments.count < 96 && (single || length >= 0.1),
          "Use up to 96 segments of at least 0.1 s.")
        segments.append(Segment(index: i, start: t, length: length, info: info))
        t += length
        if single { break }
      }
    }
    let groups = o.join ? [segments] : segments.map { [$0] }
    for g in groups {
      guard let first = g.first else { throw Problem("Empty clip.") }
      let duration = g.map(\.length).reduce(0, +) / o.speed
      try check(
        duration <= 14400 && (format != "gif" || duration <= 30),
        "GIF supports 30 seconds. Other outputs support four hours.")
      let sound = audio && first.info.audio != nil
      var args = base
      for s in g {
        args +=
          allowed + [
            "-threads", "2", "-ss", decimal(s.start), "-t", decimal(s.length), "-i",
            sources[s.index].path,
          ]
      }
      var estimate = Int64(0)
      if o.remux {
        if video { args += ["-map", "0:v:0"] }
        if sound { args += ["-map", "0:a:0"] }
        args += ["-c", "copy"]
        estimate = try Stamp(sources[first.index]).size
      } else {
        var filters = [String]()
        var concat = ""
        for (i, _) in g.enumerated() {
          if video {
            var chain = "[\(i):v:0]setpts=(PTS-STARTPTS)/\(decimal(o.speed))"
            let ratio = ["1:1": "1", "4:3": "4/3", "16:9": "16/9", "9:16": "9/16"][o.crop]
            if let r = ratio {
              chain += ",crop=w='trunc(min(iw,ih*(\(r)))/2)*2':h='trunc(min(ih,iw/(\(r)))/2)*2'"
            }
            if format == "gif" { chain += ",fps=10,scale='min(480,iw)':-2" }
            if o.recipe == .proxy { chain += ",scale='min(960,iw)':-2" }
            if g.count > 1 {
              let w = format == "gif" ? 480 : o.recipe == .proxy ? 960 : 1280
              let h = w * 9 / 16
              chain +=
                ",scale=\(w):\(h):force_original_aspect_ratio=decrease,pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2,setsar=1"
            }
            chain += ",scale=trunc(iw/2)*2:trunc(ih/2)*2"
            if !single && format != "gif" { chain += ",fps=30,format=yuv420p" }
            filters.append(chain + "[v\(i)]")
            concat += "[v\(i)]"
          }
          if sound {
            filters.append(
              "[\(i):a:0]asetpts=PTS-STARTPTS,atempo=\(decimal(o.speed)),aresample=48000,aformat=channel_layouts=stereo[a\(i)]"
            )
            concat += "[a\(i)]"
          }
        }
        let vmap = g.count > 1 ? "[v]" : "[v0]"
        let amap = g.count > 1 ? "[a]" : "[a0]"
        if g.count > 1 {
          filters.append(
            concat + "concat=n=\(g.count):v=\(video ? 1:0):a=\(sound ? 1:0)" + (video ? vmap : "")
              + (sound ? amap : ""))
        }
        args += ["-filter_complex", filters.joined(separator: ";")]
        let budget = o.kb > 0 ? (Double(o.limit) * 0.92 - 8192) * 8 / duration : 0
        let abps =
          !sound
          ? 0
          : audioCodec != "aac"
            ? 1_536_000
            : o.kb == 0 ? 128000 : min(192000, max(32000, Int(budget * (video ? 0.16 : 0.99))))
        let vbps =
          o.kb == 0
          ? (o.recipe == .proxy ? 900000 : 3_000_000) : min(50_000_000, Int(budget) - abps)
        if video {
          args += ["-map", vmap, "-c:v", videoCodec]
          if single {
            args += ["-frames:v", "1", "-update", "1"]
          } else if format != "gif" {
            try check(vbps >= 64000, "Too few bytes for video, audio and container overhead.")
            args += [
              "-preset", "veryfast", "-b:v", String(vbps), "-maxrate", String(vbps), "-bufsize",
              String(vbps), "-g", "60",
            ]
          }
        }
        if sound {
          args += ["-map", amap, "-c:a", audioCodec]
          if audioCodec == "aac" { args += ["-b:a", String(abps)] }
        }
        estimate = Int64(max(0, Double((video ? vbps : 0) + abps) * duration / 8 * 1.04 + 8192))
      }
      if ["mp4", "mov", "m4a"].contains(format) { args += ["-movflags", "+faststart"] }
      let url = next(format)
      args += ["-map_metadata", "-1", "-map_chapters", "-1", "-threads", "2", url.path]
      try tool("ffmpeg", args)
      if single {
        let im = try readImage(url)
        try record(url, "\(im.width) × \(im.height) px", input: first.index)
      } else {
        let checkup = try Probe(url)
        try check(
          abs(checkup.seconds - duration) < max(0.25, duration * 0.015)
            && (checkup.video != nil) == video && (checkup.audio != nil) == sound,
          "Duration or tracks changed unexpectedly. Review the trim and format.")
        if let a = checkup.audio, let v = checkup.video {
          let delta = abs((a.seconds ?? duration) - (v.seconds ?? duration))
          let lag = abs((Double(a.start_time ?? "") ?? 0) - (Double(v.start_time ?? "") ?? 0))
          try check(delta < 0.25 && lag < 0.15, "The audio and video timelines do not match.")
        }
        // Seek and actually decode a sample, rather than just trusting container headers.
        let sample = try tool(
          "ffmpeg",
          base + allowed + ["-threads", "2", "-ss", decimal(duration * 0.45), "-i", url.path]
            + (video
              ? [
                "-an", "-vf", "scale=16:16", "-frames:v", "1", "-f", "rawvideo", "-threads", "1",
                "pipe:1",
              ]
              : ["-vn", "-t", "0.05", "-f", "s16le", "pipe:1"]))
        try check(!sample.isEmpty, "Could not decode a seeked sample.")
        let detail =
          String(format: "%.2f s", checkup.seconds) + " · " + format.uppercased()
          + (format == "gif" ? "" : " · est. " + bytes(estimate))
        try record(url, detail, input: first.index)
      }
    }
  }
}
