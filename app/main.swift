// ClaudeUsageBar: a tiny native Touch Bar app.
//
// Puts a Claude pixel mascot and your 5-hour / weekly usage in the Touch Bar's
// Control Strip (always visible, in every app). Tap it for details and reset times.
//
// Data: ~/Library/Caches/claude-usage-bar/usage.json, written by
//  - statusline.sh, from Claude Code's status line after every reply, and
//  - refresh.sh, which this app runs every 5 minutes: it asks the official
//    Claude Code CLI (`claude -p "/usage"`, no model call, no cost) so the numbers
//    stay current while you only use the desktop app or the web.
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

/// Claude's little pixel creature, drawn from a pixel grid.
/// "#" body, "o" eye (dark, or body colour when blinking), "l"/"L" legs (two walk frames).
enum Mascot {
    static let grid = [
        "..############..",
        "..##o######o##..",
        "################",
        "..############..",
        "..LlLl....lLlL..",
    ]
    static let body = NSColor(calibratedRed: 0.851, green: 0.467, blue: 0.341, alpha: 1) // #D97757
    static let eye = NSColor(calibratedWhite: 0.08, alpha: 1)

    /// pixelW x pixelH points per pixel (terminal quadrant pixels are taller than wide).
    static func image(pixelW: CGFloat, pixelH: CGFloat, blink: Bool, step: Int) -> NSImage {
        let rows = grid.count, cols = grid[0].count
        let size = NSSize(width: CGFloat(cols) * pixelW, height: CGFloat(rows) * pixelH)
        return NSImage(size: size, flipped: true) { _ in
            for (r, line) in grid.enumerated() {
                for (c, ch) in line.enumerated() {
                    let color: NSColor?
                    switch ch {
                    case "#": color = body
                    case "o": color = blink ? body : eye
                    case "l": color = step % 2 == 0 ? body : nil
                    case "L": color = step % 2 == 1 ? body : nil
                    default: color = nil
                    }
                    guard let fill = color else { continue }
                    fill.setFill()
                    NSRect(x: CGFloat(c) * pixelW, y: CGFloat(r) * pixelH, width: pixelW, height: pixelH).fill()
                }
            }
            return true
        }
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
    var walkUntil = Date.distantPast
    var lastUpdated: Date?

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

        refreshFromCLI()
        // Ask Claude Code every 5 min; re-read the file every 10 s; animate at 2 fps.
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFromCLI() }
        }
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.tick += 1
                self.render()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ControlStrip.remove(trayItem)
    }

    func reload() {
        usage = Usage.load()
        if let u = usage?.updatedAt, u != lastUpdated {
            if lastUpdated != nil { walkUntil = Date().addingTimeInterval(4) } // happy walk on new data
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
        let blink = tick % 10 == 0
        let step = Date() < walkUntil ? tick : 0
        trayButton.image = Mascot.image(pixelW: 1.75, pixelH: 3.5, blink: blink, step: step)
        bigMascot.image = Mascot.image(pixelW: 2.5, pixelH: 5, blink: blink, step: step)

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
            updatedLabel.stringValue = mins < 1 ? "刚刚更新" : mins < 60 ? "\(mins) 分钟前更新" : "\(mins / 60) 小时前更新"
        } else {
            updatedLabel.stringValue = "用一次 Claude Code 后显示"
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
