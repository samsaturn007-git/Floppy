// Measure aggregate activity without walking the mount, sampling file paths,
// attaching a debugger, or touching any of the user's cloud data.
import Darwin
import Foundation

func stop(_ message: String) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 3, let pid = pid_t(arguments[1]), pid > 0,
      let duration = UInt32(arguments[2]), (1...3600).contains(duration) else {
  stop("Usage: swift Scripts/MeasureDrive.swift <Floppy helper PID> <seconds 1–3600>")
}

func sample() -> rusage_info_v2 {
  var path = [CChar](repeating: 0, count: 4096)
  guard proc_pidpath(pid, &path, UInt32(path.count)) > 0,
        String(cString: path).hasSuffix("/Floppy.app/Contents/MacOS/rclone") else {
    stop("The selected Floppy helper is no longer running or is unavailable.")
  }
  var usage = rusage_info_v2()
  let status = withUnsafeMutablePointer(to: &usage) {
    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
      proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
    }
  }
  guard status == 0 else { stop("Could not read helper counters.") }
  return usage
}

let start = sample()
let clock = ContinuousClock()
let begin = clock.now
Thread.sleep(forTimeInterval: TimeInterval(duration))
let end = sample()
let elapsed = begin.duration(to: clock.now)
guard start.ri_proc_start_abstime == end.ri_proc_start_abstime,
      end.ri_diskio_bytesread >= start.ri_diskio_bytesread,
      end.ri_diskio_byteswritten >= start.ri_diskio_byteswritten else {
  stop("The helper changed during the measurement. Repeat with a stable mount.")
}
print("Floppy helper over", elapsed)
print("Local disk bytes read", end.ri_diskio_bytesread - start.ri_diskio_bytesread)
print("Local disk bytes written", end.ri_diskio_byteswritten - start.ri_diskio_byteswritten)
print("Physical footprint in bytes", start.ri_phys_footprint, "→", end.ri_phys_footprint)
