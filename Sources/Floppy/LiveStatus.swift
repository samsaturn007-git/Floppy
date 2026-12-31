import Core
import Darwin
import Foundation
import IOKit.ps
import SwiftUI

struct SystemReading {
  let when: TimeInterval
  let ticks: [UInt32]?
  let wired: Int64?
  let received, sent: UInt64?
  let battery: Int?
  let available: Int64?
  var diskRead: UInt64?
  var diskWritten: UInt64?

  static func diskCounters() -> (UInt64?, UInt64?) {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS
    else { return (nil, nil) }
    defer { IOObjectRelease(iterator) }
    var read: UInt64?, written: UInt64?
    while true {
      let service = IOIteratorNext(iterator)
      guard service != 0 else { break }
      defer { IOObjectRelease(service) }
      guard let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: NSNumber],
        let r = stats["Bytes (Read)"], let w = stats["Bytes (Write)"] else { continue }
      read = (read ?? 0) &+ r.uint64Value
      written = (written ?? 0) &+ w.uint64Value
    }
    return (read, written)
  }

  static func read() -> Self {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var cpu = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: cpu) / MemoryLayout<integer_t>.stride)
    let cpuResult = withUnsafeMutablePointer(to: &cpu) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    let ticks = cpu.cpu_ticks
    var vm = vm_statistics64()
    count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.stride)
    let vmResult = withUnsafeMutablePointer(to: &vm) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(host, HOST_VM_INFO64, $0, &count)
      }
    }
    var incoming: UInt64?, outgoing: UInt64?
    var addresses: UnsafeMutablePointer<ifaddrs>?
    if getifaddrs(&addresses) == 0, let head = addresses {
      defer { freeifaddrs(head) }
      for ptr in sequence(first: head, next: { $0.pointee.ifa_next }) {
        let address = ptr.pointee
        guard address.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
              address.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
              address.ifa_flags & UInt32(IFF_UP) != 0,
              let data = address.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
        incoming = (incoming ?? 0) + UInt64(data.ifi_ibytes)
        outgoing = (outgoing ?? 0) + UInt64(data.ifi_obytes)
      }
    }
    var charge: Int?
    if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
       let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
      for entry in sources {
        guard let values = IOPSGetPowerSourceDescription(info, entry)?.takeUnretainedValue() as? [String: Any],
              values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              let capacity = values[kIOPSMaxCapacityKey] as? Int, capacity > 0,
              let now = values[kIOPSCurrentCapacityKey] as? Int, (0...capacity).contains(now) else { continue }
        charge = Int((100 * Double(now) / Double(capacity)).rounded())
      }
    }
    let home = FileManager.default.homeDirectoryForCurrentUser
    let free = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
    let disk = diskCounters()
    return Self(when: ProcessInfo.processInfo.systemUptime,
                ticks: cpuResult == KERN_SUCCESS ? [ticks.0, ticks.1, ticks.2, ticks.3] : nil,
                wired: vmResult == KERN_SUCCESS ? Int64(vm.wire_count) * Int64(vm_kernel_page_size) : nil,
                received: incoming, sent: outgoing, battery: charge, available: free.map(Int64.init),
                diskRead: disk.0, diskWritten: disk.1)
  }

  func cpu(since older: Self) -> Double? {
    guard let current = ticks, let last = older.ticks, current.count == 4, last.count == 4 else { return nil }
    let delta = zip(current, last).map { Double($0 &- $1) }
    let total = delta.reduce(0, +)
    return total > 0 ? 1 - delta[Int(CPU_STATE_IDLE)] / total : nil
  }

  func rate(_ key: KeyPath<Self, UInt64?>, since older: Self) -> Int64? {
    let interval = when - older.when
    guard interval > 0, interval < 6, let new = self[keyPath: key], let old = older[keyPath: key], new >= old else { return nil }
    return Int64(exactly: (Double(new - old) / interval).rounded())
  }
}

struct ProcessReading: Identifiable {
  let id: String
  let pid: Int
  let name: String
  let cpu: Double
  let resident: Int64
  static func sample(_ invoke: SystemCommand.Invoke = SystemCommand.run) throws -> [Self] {
    let rows = try invoke(.ps, ["-A", "-o", "pid=,lstart=,%cpu=,rss=,comm="])
    return rows.split(separator: "\n").compactMap { line -> Self? in
      let fields = line.split(maxSplits: 8, whereSeparator: \.isWhitespace)
      guard fields.count == 9, let pid = Int(fields[0]), pid > 0, let cpu = Double(fields[6]), cpu.isFinite,
        let kb = Int64(fields[7]), (0...Int64.max / 1024).contains(kb) else { return nil }
      let name = (String(fields[8]) as NSString).lastPathComponent
      return Self(id: fields.prefix(6).joined(separator: " ") + name, pid: pid, name: name, cpu: cpu, resident: kb * 1024)
    }.sorted { $0.cpu > $1.cpu }
  }
}

struct PressureWatch {
  var started: TimeInterval?
  var snoozedUntil: TimeInterval = 0
  mutating func observe(cpu: Double?, now: TimeInterval) -> Bool {
    guard let cpu, cpu >= 0.9, now >= snoozedUntil else { started = nil; return false }
    if started == nil { started = now }
    return now - (started ?? now) >= 20
  }
  mutating func snooze(_ now: TimeInterval) { snoozedUntil = now + 900; started = nil }
}

struct LiveStatus: View {
  @EnvironmentObject private var model: Model
  @Local private var current: SystemReading?
  @Local private var previous: SystemReading?
  @Local private var paused = false
  @Local private var watch = PressureWatch()
  @Local private var warning = false
  @Local private var inspecting = false
  @Local private var processes = [ProcessReading]()
  @Local private var pin: ProcessReading?
  @Local private var query = ""
  @Environment(\.scenePhase) private var phase

  private var values: some View {
    let cpu = previous.flatMap { current?.cpu(since: $0) }
    let down = previous.flatMap { current?.rate(\.received, since: $0) }
    let up = previous.flatMap { current?.rate(\.sent, since: $0) }
    let read = previous.flatMap { current?.rate(\.diskRead, since: $0) }
    let write = previous.flatMap { current?.rate(\.diskWritten, since: $0) }
    return VStack(spacing: 9) {
      measurement("CPU usage", "cpu", cpu.map { $0.formatted(.percent.precision(.fractionLength(0))) })
      measurement("Wired memory", "memorychip", current?.wired.map { bytes($0) + " of " + bytes(Int64(ProcessInfo.processInfo.physicalMemory)) })
      measurement("Free on home disk", "internaldrive", current?.available.map(bytes))
      measurement("Disk read", "arrow.down.doc", read.map { bytes($0) + "/s" })
      measurement("Disk write", "arrow.up.doc", write.map { bytes($0) + "/s" })
      measurement("Battery charge", "battery.75percent", current?.battery.map { "\($0)%" })
      Divider()
      measurement("Received", "arrow.down.circle", down.map { bytes($0) + "/s" })
      measurement("Sent", "arrow.up.circle", up.map { bytes($0) + "/s" })
      measurement("Floppy", "arrow.triangle.2.circlepath", model.busy ?? "\(model.pending.count + model.outstandingPlacements) pending transfers")
      measurement("GPU load & temperature", "thermometer.medium", Self.sensorStatus)
    }.padding(16).card()
  }

  static let sensorStatus = "Unavailable · no supported sensor"

  private func processRow(_ process: ProcessReading) -> some View {
    HStack {
      Button(pin?.id == process.id ? "Unpin" : "Pin", systemImage: pin?.id == process.id ? "pin.slash" : "pin") {
        pin = pin?.id == process.id ? nil : process
      }.labelStyle(.iconOnly).accessibilityLabel((pin?.id == process.id ? "Unpin " : "Pin ") + process.name)
      Text(process.name).lineLimit(1).truncationMode(.middle)
      Text("#\(process.pid)").font(.caption).foregroundStyle(.secondary)
      Spacer()
      Text(String(format: "%.1f%%", process.cpu)).monospacedDigit()
      Text(bytes(process.resident)).monospacedDigit().frame(width: 90, alignment: .trailing)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("This Mac").font(.title2.weight(.semibold))
        Spacer()
        Button(inspecting ? "Overview" : "Processes") { inspecting.toggle() }
        Button(paused ? "Resume" : "Pause", systemImage: paused ? "play" : "pause") { paused.toggle() }
      }
      if warning {
        HStack {
          Label("CPU at 90% or higher for 20 seconds", systemImage: "cpu").foregroundStyle(FloppyStyle.amber)
          Spacer()
          Button("Snooze 15 min") { watch.snooze(ProcessInfo.processInfo.systemUptime); warning = false }
        }
      }
      if let pin {
        if let row = processes.first(where: { $0.id == pin.id }) { processRow(row) }
        else { Button("Pinned process unavailable · Unpin") { self.pin = nil } }
      }
      if inspecting {
        TextField("Filter processes", text: $query).textFieldStyle(.roundedBorder)
        Text("CPU is per core. Resident memory includes shared pages. High usage can come from builds, indexing or media exports.")
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        List(processes.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }) { process in
          processRow(process)
        }.listSurface().overlay { if processes.isEmpty { Text("Process list unavailable") } }
      } else {
        ScrollView {
          values
          Text("Disk counters cover reporting drives. VPN traffic may count twice. Samples stay in memory. Unsupported counters are unavailable.")
            .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
      }
      Button("Inspect in Activity Monitor", systemImage: "arrow.up.right.square") {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
          NSWorkspace.shared.open(app)
        } else { model.alert = "Activity Monitor is unavailable." }
      }.buttonStyle(.link)
    }.frame(height: 381)
    .task(id: paused || phase == .background) {
      guard !paused && phase != .background else { return }
      previous = nil
      current = nil
      watch.started = nil
      warning = false
      while !Task.isCancelled {
        let list = inspecting || pin != nil
        let (reading, rows) = await Task.detached(priority: .background) {
          (SystemReading.read(), list ? (try? ProcessReading.sample()) ?? [] : [])
        }.value
        if Task.isCancelled { return }
        previous = current
        current = reading
        processes = rows
        warning = watch.observe(cpu: previous.flatMap { reading.cpu(since: $0) }, now: reading.when)
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
      }
    }
  }

  private func measurement(_ title: String, _ icon: String, _ value: String?) -> some View {
    HStack {
      Label(title, systemImage: icon).foregroundStyle(FloppyStyle.muted)
      Spacer()
      Text(value ?? (previous == nil && !paused ? "Measuring…" : "Unavailable"))
        .monospacedDigit().lineLimit(1).truncationMode(.middle)
    }.accessibilityElement(children: .combine)
  }
}
