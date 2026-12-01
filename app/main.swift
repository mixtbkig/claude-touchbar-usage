// ClaudeUsageBar: a tiny native Touch Bar app.
//
// Puts a Claude pixel mascot and your 5-hour / weekly usage in the Touch Bar's
// Control Strip (always visible, in every app). Tap it for details and reset times.
//
// Data: ~/Library/Caches/claude-usage-bar/usage.json, written by
//  - statusline.sh, from Claude Code's status line after every reply, and
//  - refresh.sh, which this app runs only while Claude is working (every 3 min,
//    plus once when it stops): it asks the official Claude Code CLI
//    (`claude -p "/usage"`, no model call, no cost), so the numbers stay current
//    while you only use the desktop app or the web. When idle, nothing is queried.
// The app never touches tokens or the Keychain itself.
//
// Showing an item in the Control Strip needs two private macOS calls (the same
// ones Pock / MTMR use): NSTouchBarItem.addSystemTrayItem and
// DFRElementSetControlStripPresenceForIdentifier. They are looked up at runtime,
// so the app still builds with only the Command Line Tools.

import AppKit

// MARK: - Usage file

struct UsageWindow {
    var percent: Int?
    var resetsAt: Date?
}

struct Usage {
    var fiveHour = UsageWindow()
    var sevenDay = UsageWindow()
    var updatedAt: Date?

    static let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/claude-usage-bar/usage.json")

    static func load(now: Date = Date()) -> Usage? {
        guard let data = try? Data(contentsOf: fileURL),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func window(_ key: String) -> UsageWindow {
            guard let w = obj[key] as? [String: Any],
                  let u = (w["utilization"] as? NSNumber)?.doubleValue else { return UsageWindow() }
            let reset = (w["resets_at"] as? String).flatMap(parseISO)
            // A window whose reset time has passed has started over.
            if let r = reset, r <= now { return UsageWindow(percent: 0, resetsAt: nil) }
            return UsageWindow(percent: Int(u.rounded()), resetsAt: reset)
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        return Usage(fiveHour: window("five_hour"), sevenDay: window("seven_day"),
                     updatedAt: attrs?[.modificationDate] as? Date)
    }

    static func parseISO(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    var worst: Int { max(fiveHour.percent ?? 0, sevenDay.percent ?? 0) }
}

func levelColor(_ p: Int?) -> NSColor {
    guard let p = p else { return .secondaryLabelColor }
    if p >= 90 { return NSColor(calibratedRed: 1.00, green: 0.36, blue: 0.33, alpha: 1) }
    if p >= 70 { return NSColor(calibratedRed: 1.00, green: 0.78, blue: 0.25, alpha: 1) }
    return NSColor(calibratedRed: 0.42, green: 0.85, blue: 0.48, alpha: 1)
}

func resetText(_ d: Date?) -> String {
    guard let d = d else { return "" }
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = d.timeIntervalSinceNow < 24 * 3600 ? "HH:mm" : "EEE HH:mm"
    return "↻" + f.string(from: d)
}

// MARK: - Pixel mascot

enum Mood { case working, celebrate, idle, lazy, sleep }

/// Claude's little pixel creature, drawn on a small pixel canvas with a few moods:
///  working   -> hops, and spins now and then (sweats when usage >= 90%)
///  celebrate -> jumps under confetti (a task finished, or a window reset)
///  idle      -> stands, blinks, looks around
///  lazy      -> sits down, eyes drift, yawns     (idle > 2 min)
///  sleep     -> sits, eyes closed, floating Zzz   (idle > 10 min)
enum Mascot {
    static let W = 22, H = 8
    /// Body rows; "o" are the eyes.
    static let base: [[Character]] = [
        "..############..",
        "..##o######o##..",
        "################",
        "..############..",
    ].map { Array($0) }
    static let legsA = [3, 5, 10, 12], legsB = [2, 4, 11, 13]

    static let palette: [NSColor] = [
        .clear,
        NSColor(calibratedRed: 0.851, green: 0.467, blue: 0.341, alpha: 1), // 1 body #D97757
        NSColor(calibratedWhite: 0.08, alpha: 1),                            // 2 eye
        NSColor(calibratedWhite: 0.85, alpha: 1),                            // 3 Zzz
        NSColor(calibratedRed: 1.00, green: 0.80, blue: 0.25, alpha: 1),     // 4..8 confetti
        NSColor(calibratedRed: 0.40, green: 0.80, blue: 1.00, alpha: 1),
        NSColor(calibratedRed: 1.00, green: 0.45, blue: 0.65, alpha: 1),
        NSColor(calibratedRed: 0.50, green: 0.90, blue: 0.50, alpha: 1),
        NSColor(calibratedRed: 0.80, green: 0.60, blue: 1.00, alpha: 1),
        NSColor(calibratedRed: 0.45, green: 0.70, blue: 1.00, alpha: 1),     // 9 sweat
        NSColor(calibratedWhite: 0.08, alpha: 1),                            // 10 closed eye (thin line)
    ]

    enum Eyes { case open, closed, left, right, hidden }

    /// One animation frame as palette indices, H rows x W columns. `t` counts 0.25 s ticks.
    static func frame(mood: Mood, t: Int, worst: Int) -> [[UInt8]] {
        var g = Array(repeating: Array(repeating: UInt8(0), count: W), count: H)
        func put(_ x: Int, _ y: Int, _ v: UInt8) {
            if x >= 0 && x < W && y >= 0 && y < H { g[y][x] = v }
        }
        let x0 = 3
        /// Draw the body at row y0, squeezed horizontally by `scale` (for spinning).
        func body(_ y0: Int, scale: Double = 1, eyes: Eyes, legs: [Int]?) {
            for tc in 0..<16 {
                let sc = Int(((Double(tc) - 7.5) / max(scale, 0.05) + 7.5).rounded())
                guard sc >= 0 && sc < 16 else { continue }
                for r in 0..<4 {
                    let ch = base[r][sc]
                    if ch == "#" { put(x0 + tc, y0 + r, 1) }
                    if ch == "o" {
                        put(x0 + tc, y0 + r, eyes == .open ? 2 : 1)
                    }
                }
                if let legs = legs, legs.contains(sc) { put(x0 + tc, y0 + 4, 1) }
            }
            // Closed eyes: a short dark line.
            if eyes == .closed && scale >= 1 {
                for x in [4, 5, 10, 11] { put(x0 + x, y0 + 1, 10) }
            }
            // Looking sideways: the eye moves one pixel.
            if eyes == .left || eyes == .right {
                let d = eyes == .left ? -1 : 1
                put(x0 + 4 + d, y0 + 1, 2)
                put(x0 + 11 + d, y0 + 1, 2)
            }
        }

        switch mood {
        case .working:
            let phase = t % 32
            if phase < 24 {
                // Hop: up two rows and back, legs tucked in the air.
                let hop = [0, 1, 2, 1][phase % 4]
                body(2 - hop, eyes: phase % 12 == 0 ? .closed : .open, legs: hop == 0 ? legsA : legsB)
            } else {
                // Spin: squeeze to the side, show the back, come round again.
                let scales = [0.6, 0.2, 0.6, 1.0, 0.6, 0.2, 0.6, 1.0]
                let i = phase - 24
                body(2, scale: scales[i], eyes: (i == 3 || i == 1 || i == 5) ? .hidden : .open,
                     legs: (i % 2 == 0) ? legsA : legsB)
            }
            if worst >= 90 { put(x0 + 15, 1 + (t / 2) % 3, 9) } // sweat drop
        case .celebrate:
            for i in 0..<12 {  // confetti behind the mascot
                let x = (i * 7 + 2 + (t / 3) * (i % 2 == 0 ? 1 : -1) + W * 4) % W
                let y = (t + i * 3) % (H + 3) - 2
                put(x, y, UInt8(4 + i % 5))
            }
            let hop = [0, 1, 2, 1][t % 4]
            body(2 - hop, eyes: .open, legs: hop == 0 ? legsA : legsB)
        case .idle:
            let look = (t / 16) % 6
            let eyes: Eyes = t % 14 == 0 ? .closed : look == 2 ? .left : look == 4 ? .right : .open
            body(2, eyes: eyes, legs: legsA)
        case .lazy:
            let eyes: Eyes = (t % 48) < 5 ? .closed : ((t / 20) % 2 == 0 ? .left : .right)
            body(3, eyes: eyes, legs: nil)
        case .sleep:
            body(3, eyes: .closed, legs: nil)
            let n = (t / 4) % 4  // 0..3 z's, rising
            for k in 0..<min(n, 3) {  // little "z"s drifting up, two pixels wide
                put(x0 + 14 + 2 * k, 2 - k, 3)
                put(x0 + 15 + 2 * k, 2 - k, 3)
            }
        }
        return g
    }

    /// pixelW x pixelH points per pixel (terminal quadrant pixels are taller than wide).
    static func image(_ g: [[UInt8]], pixelW: CGFloat, pixelH: CGFloat) -> NSImage {
        let size = NSSize(width: CGFloat(W) * pixelW, height: CGFloat(H) * pixelH)
        return NSImage(size: size, flipped: true) { _ in
            for (r, row) in g.enumerated() {
                for (c, v) in row.enumerated() where v != 0 {
                    let x = CGFloat(c) * pixelW, y = CGFloat(r) * pixelH
                    if v == 10 {
                        // Closed eye: body colour with a thin dark line near the bottom.
                        palette[1].setFill()
                        NSRect(x: x, y: y, width: pixelW, height: pixelH).fill()
                        palette[10].setFill()
                        NSRect(x: x, y: y + pixelH * 0.55, width: pixelW, height: max(1, pixelH * 0.3)).fill()
                    } else {
                        palette[Int(v)].setFill()
                        NSRect(x: x, y: y, width: pixelW, height: pixelH).fill()
                    }
                }
            }
            return true
        }
    }
}

// MARK: - Is Claude working?

/// Claude counts as "working" when Claude Code (the `claude` CLI) is using CPU,
/// a Claude Code transcript was just written, or the Claude desktop app uses
/// clearly more CPU than it usually does. The desktop app burns a few percent
/// even when idle (window animations, spinners), so a fixed threshold misfires:
/// we compare against its own recent low level instead.
struct ActivitySample {
    var gui = 0.0        // Claude.app and its helpers
    var cli = 0.0        // claude CLI processes
    var transcript = false
}

enum Activity {
    static let projects = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/projects")

    static func sample() -> ActivitySample {
        var s = cpu()
        s.transcript = transcriptTouched(within: 15)
        return s
    }

    /// %CPU of the Claude desktop app and of `claude` CLI processes
    /// (ignoring our own `claude -p /usage` checks).
    static func cpu() -> ActivitySample {
        var s = ActivitySample()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-A", "-o", "%cpu=,args="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return s }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let sp = trimmed.firstIndex(of: " "), let cpu = Double(trimmed[..<sp]) else { continue }
            let args = trimmed[sp...].trimmingCharacters(in: .whitespaces)
            if args.contains("/usage") { continue }
            let exe = args.split(separator: " ").first.map(String.init) ?? ""
            if args.contains("/Claude.app/Contents/") { s.gui += cpu }
            else if exe == "claude" || exe.hasSuffix("/claude") { s.cli += cpu }
        }
        return s
    }

    /// Decides "busy" from the newest sample plus the recent history of the
    /// desktop app's CPU (oldest first, newest last).
    static func isBusy(_ s: ActivitySample, guiHistory: [Double]) -> Bool {
        if s.transcript || s.cli >= 5 { return true }
        let base = baseline(guiHistory)
        let recent = guiHistory.suffix(3)
        // Two of the last three samples clearly above the usual level.
        return recent.filter { $0 - base >= 12 }.count >= 2
    }

    /// The desktop app's usual idle level: the 20th percentile of the history.
    static func baseline(_ h: [Double]) -> Double {
        guard !h.isEmpty else { return 0 }
        let sorted = h.sorted()
        return sorted[Int(Double(sorted.count - 1) * 0.2)]
    }

    static func transcriptTouched(within seconds: TimeInterval) -> Bool {
        let fm = FileManager.default
        guard let projectDirs = try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil) else { return false }
        let cutoff = Date().addingTimeInterval(-seconds)
        for dir in projectDirs {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for f in files where f.pathExtension == "jsonl" {
                if let m = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m > cutoff {
                    return true
                }
            }
        }
        return false
    }
}

// MARK: - Private Touch Bar API (looked up at runtime)

enum ControlStrip {
    typealias SetPresence = @convention(c) (NSString, Bool) -> Void
    typealias ShowCloseBox = @convention(c) (Bool) -> Void

    static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY)

    static func setPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        unsafeBitCast(sym, to: SetPresence.self)(id.rawValue as NSString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        unsafeBitCast(sym, to: ShowCloseBox.self)(on)
    }

    static func add(_ item: NSTouchBarItem) {
        let cls: AnyObject = NSTouchBarItem.self
        let sel = NSSelectorFromString("addSystemTrayItem:")
        if cls.responds(to: sel) { _ = cls.perform(sel, with: item) }
        setPresence(item.identifier, true)
    }

    static func remove(_ item: NSTouchBarItem) {
        let cls: AnyObject = NSTouchBarItem.self
        let sel = NSSelectorFromString("removeSystemTrayItem:")
        if cls.responds(to: sel) { _ = cls.perform(sel, with: item) }
        setPresence(item.identifier, false)
    }

    static func present(_ bar: NSTouchBar, trayID: NSTouchBarItem.Identifier) {
        let cls: AnyObject = NSTouchBar.self
        for name in ["presentSystemModalTouchBar:systemTrayItemIdentifier:",
                     "presentSystemModalFunctionBar:systemTrayItemIdentifier:"] {
            let sel = NSSelectorFromString(name)
            if cls.responds(to: sel) { _ = cls.perform(sel, with: bar, with: trayID.rawValue as NSString); return }
        }
    }

    static func dismiss(_ bar: NSTouchBar) {
        let cls: AnyObject = NSTouchBar.self
        for name in ["dismissSystemModalTouchBar:", "dismissSystemModalFunctionBar:"] {
            let sel = NSSelectorFromString(name)
            if cls.responds(to: sel) { _ = cls.perform(sel, with: bar); return }
        }
    }
}

// MARK: - App

extension NSTouchBarItem.Identifier {
    static let tray = NSTouchBarItem.Identifier("com.mixtbkig.claude-usage-bar.tray")
    static let bigMascot = NSTouchBarItem.Identifier("com.mixtbkig.claude-usage-bar.mascot")
    static let fiveHour = NSTouchBarItem.Identifier("com.mixtbkig.claude-usage-bar.5h")
    static let sevenDay = NSTouchBarItem.Identifier("com.mixtbkig.claude-usage-bar.7d")
    static let updated = NSTouchBarItem.Identifier("com.mixtbkig.claude-usage-bar.updated")
    static let quit = NSTouchBarItem.Identifier("com.mixtbkig.claude-usage-bar.quit")
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate {
    let trayItem = NSCustomTouchBarItem(identifier: .tray)
    let trayButton = NSButton(title: "", target: nil, action: nil)
    let bigMascot = NSImageView()
    let fiveLabel = NSTextField(labelWithString: "")
    let sevenLabel = NSTextField(labelWithString: "")
    let updatedLabel = NSTextField(labelWithString: "")
    lazy var detailBar: NSTouchBar = {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [.bigMascot, .fiveHour, .sevenDay, .flexibleSpace, .updated, .quit]
        return bar
    }()

    var usage: Usage?
    var refreshing = false
    var lastRefresh = Date.distantPast
    static let refreshScript = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-touchbar/refresh.sh").path
    var tick = 0
    var lastUpdated: Date?
    // Activity: refresh only while Claude is working, plus once when it stops.
    var lastActive = Date.distantPast
    var working = false
    var idleSince = Date()
    var celebrateUntil = Date.distantPast
    var checkingActivity = false
    var guiHistory: [Double] = []
    static let workRefreshInterval: TimeInterval = 180

    func applicationDidFinishLaunching(_ notification: Notification) {
        trayButton.target = self
        trayButton.action = #selector(showDetails)
        trayButton.imagePosition = .imageLeft
        trayButton.bezelColor = NSColor(calibratedWhite: 0.18, alpha: 1)
        trayItem.view = trayButton

        for label in [fiveLabel, sevenLabel] { label.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold) }
        updatedLabel.font = .systemFont(ofSize: 12)
        updatedLabel.textColor = .secondaryLabelColor

        ControlStrip.showCloseBox(true)
        reload()
        render()
        ControlStrip.add(trayItem)

        refreshFromCLI()   // once at start
        // Check whether Claude is working every 5 s; re-read the file every 10 s; animate at 4 fps.
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkActivity() }
        }
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.tick += 1
                self.render()
            }
        }
    }

    func checkActivity() {
        guard !checkingActivity else { return }
        checkingActivity = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let sample = Activity.sample()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.applyActivity(sample) }
            }
        }
    }

    func applyActivity(_ sample: ActivitySample) {
        checkingActivity = false
        let now = Date()
        guiHistory.append(sample.gui)
        if guiHistory.count > 360 { guiHistory.removeFirst(guiHistory.count - 360) }   // 30 minutes
        let busy = Activity.isBusy(sample, guiHistory: guiHistory)
        logActivity(sample, busy: busy)
        if busy { lastActive = now }
        let nowWorking = now.timeIntervalSince(lastActive) < 20
        if nowWorking {
            // While Claude works: ask for usage every 3 minutes.
            if now.timeIntervalSince(lastRefresh) > Self.workRefreshInterval { refreshFromCLI() }
        } else if working {
            // Claude just finished: one last check, and a little celebration.
            refreshFromCLI()
            celebrateUntil = now.addingTimeInterval(3)
            idleSince = now
        }
        working = nowWorking
    }

    /// Keeps a small log of activity samples, handy for tuning the thresholds:
    /// ~/Library/Caches/claude-usage-bar/activity.log
    func logActivity(_ s: ActivitySample, busy: Bool) {
        let url = Usage.fileURL.deletingLastPathComponent().appendingPathComponent("activity.log")
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        let line = String(format: "%@ gui=%.1f base=%.1f cli=%.1f transcript=%d busy=%d\n",
                          f.string(from: Date()), s.gui, Activity.baseline(guiHistory), s.cli,
                          s.transcript ? 1 : 0, busy ? 1 : 0)
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 200_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: url, atomically: false, encoding: .utf8)
        }
    }

    var mood: Mood {
        let now = Date()
        if now < celebrateUntil { return .celebrate }
        if working { return .working }
        let idle = now.timeIntervalSince(idleSince)
        if idle < 120 { return .idle }
        if idle < 600 { return .lazy }
        return .sleep
    }

    func applicationWillTerminate(_ notification: Notification) {
        ControlStrip.remove(trayItem)
    }

    func reload() {
        let old = usage
        usage = Usage.load()
        if let u = usage?.updatedAt, u != lastUpdated {
            // A window that reset (usage went down) is worth some confetti.
            if let o = old, let n = usage,
               (n.fiveHour.percent ?? 0) < (o.fiveHour.percent ?? 0) || (n.sevenDay.percent ?? 0) < (o.sevenDay.percent ?? 0) {
                celebrateUntil = Date().addingTimeInterval(3)
            }
            lastUpdated = u
        }
    }

    /// Runs refresh.sh (`claude -p "/usage"`) in the background, then reloads.
    func refreshFromCLI() {
        guard !refreshing, FileManager.default.isExecutableFile(atPath: Self.refreshScript) else { return }
        refreshing = true
        lastRefresh = Date()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Self.refreshScript]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.refreshing = false
                    self?.reload()
                    self?.render()
                }
            }
        }
        do { try p.run() } catch { refreshing = false }
    }

    func render() {
        let frame = Mascot.frame(mood: mood, t: tick, worst: usage?.worst ?? 0)
        trayButton.image = Mascot.image(frame, pixelW: 1.5, pixelH: 3)
        bigMascot.image = Mascot.image(frame, pixelW: 2.5, pixelH: 3.6)

        let title = NSMutableAttributedString()
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        func part(_ s: String, _ c: NSColor) {
            title.append(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: c]))
        }
        if let u = usage {
            part(" \(u.fiveHour.percent.map(String.init) ?? "--")", levelColor(u.fiveHour.percent))
            part("·", .secondaryLabelColor)
            part("\(u.sevenDay.percent.map(String.init) ?? "--")", levelColor(u.sevenDay.percent))
        } else {
            part(" --", .secondaryLabelColor)
        }
        trayButton.attributedTitle = title

        func line(_ name: String, _ w: UsageWindow?) -> NSAttributedString {
            let s = NSMutableAttributedString(string: name + " ", attributes: [.foregroundColor: NSColor.white])
            s.append(NSAttributedString(string: w?.percent.map { "\($0)%" } ?? "--",
                                        attributes: [.foregroundColor: levelColor(w?.percent)]))
            let r = resetText(w?.resetsAt)
            if !r.isEmpty {
                s.append(NSAttributedString(string: " " + r, attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
            }
            return s
        }
        fiveLabel.attributedStringValue = line("5小时", usage?.fiveHour)
        sevenLabel.attributedStringValue = line("本周", usage?.sevenDay)
        if let d = usage?.updatedAt {
            let mins = Int(-d.timeIntervalSinceNow / 60)
            let ago = mins < 1 ? "刚刚更新" : mins < 60 ? "\(mins) 分钟前更新" : "\(mins / 60) 小时前更新"
            let state: String
            switch mood {
            case .working: state = "Claude 干活中 · "
            case .celebrate: state = "完成！· "
            case .idle: state = ""
            case .lazy: state = "摸鱼中 · "
            case .sleep: state = "睡着了 · "
            }
            updatedLabel.stringValue = state + ago
        } else {
            updatedLabel.stringValue = "等待数据，点小人可刷新"
        }
    }

    @objc func showDetails() {
        if Date().timeIntervalSince(lastRefresh) > 30 { refreshFromCLI() }
        reload()
        render()
        ControlStrip.present(detailBar, trayID: .tray)
    }

    @objc func quit() {
        ControlStrip.dismiss(detailBar)
        NSApp.terminate(nil)
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: id)
        switch id {
        case .bigMascot: item.view = bigMascot
        case .fiveHour: item.view = fiveLabel
        case .sevenDay: item.view = sevenLabel
        case .updated: item.view = updatedLabel
        case .quit:
            let b = NSButton(title: "退出", target: self, action: #selector(quit))
            b.bezelColor = NSColor(calibratedWhite: 0.25, alpha: 1)
            item.view = b
        default: return nil
        }
        return item
    }
}

// Only one copy at a time.
let bundleID = Bundle.main.bundleIdentifier ?? "com.mixtbkig.claude-usage-bar"
if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
