import AppKit
import SwiftUI

let app = NSApplication.shared
let args = CommandLine.arguments

if let i = args.firstIndex(of: "--icon-sheet"), i + 1 < args.count {
    // Debug aid: render the menu bar icon in every VPN state and grade to a PNG.
    // Usage: NetQualityBar --icon-sheet out.png
    do {
        try ShieldImage.writeSheet(to: URL(fileURLWithPath: args[i + 1]))
        exit(0)
    } catch {
        print("icon sheet failed: \(error)")
        exit(1)
    }
} else if args.contains("--menu-check") {
    // Debug aid: print the sizes of the dropdown's custom views, as built for the real menu.
    MainActor.assumeIsolated { print(AppDelegate().describeMenuViews()) }
    exit(0)
} else if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    // Debug aid: run the real monitor for N seconds, then render the dropdown to a PNG and exit.
    // Usage: NetQualityBar --snapshot out.png [seconds]
    let path = args[i + 1]
    let seconds = i + 2 < args.count ? Double(args[i + 2]) ?? 40 : 40
    MainActor.assumeIsolated {
        let monitor = Monitor()
        monitor.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            // Approximates the menu: header, separator, metrics at a typical menu width.
            let view = VStack(spacing: 4) {
                ScoreHeaderView(monitor: monitor)
                Divider().padding(.horizontal, 10)
                MetricsView(monitor: monitor)
                Divider().padding(.horizontal, 10)
                LeakCheckView(monitor: monitor)
            }
            .padding(.vertical, 5)
            .frame(width: 270)
            .background(Color(nsColor: .windowBackgroundColor))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            if let cg = renderer.cgImage {
                let rep = NSBitmapImageRep(cgImage: cg)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            print("score=\(monitor.displayedScore.map(String.init) ?? "nil") raw=\(monitor.result.score.map(String.init) ?? "nil") provisional=\(monitor.result.provisional) vpn=\(monitor.vpnStatus) leaks=\(monitor.leakReport.outcomes.map { "\($0.key.rawValue):\($0.value)" }.sorted()) metrics=\(monitor.metrics)")
            exit(0)
        }
    }
    app.setActivationPolicy(.prohibited)
    app.run()
} else {
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
    app.run()
}
