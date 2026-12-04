import Foundation

struct SpeedResult {
    var downloadMbps: Double
    var uploadMbps: Double
    var date: Date
}

/// Occasional throughput test using Apple's built-in `networkQuality` tool.
enum SpeedTester {
    static func run(maxSeconds: Int = 20) async -> SpeedResult? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
                // -c: JSON output, -s: sequential download then upload (cleaner per-direction numbers)
                p.arguments = ["-c", "-s", "-M", String(maxSeconds)]
                let out = Pipe()
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch {
                    cont.resume(returning: nil)
                    return
                }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let dl = (json["dl_throughput"] as? NSNumber)?.doubleValue,
                      let ul = (json["ul_throughput"] as? NSNumber)?.doubleValue else {
                    cont.resume(returning: nil)
                    return
                }
                cont.resume(returning: SpeedResult(downloadMbps: dl / 1_000_000, uploadMbps: ul / 1_000_000, date: Date()))
            }
        }
    }
}
