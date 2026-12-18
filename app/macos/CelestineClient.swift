// Celestine Client's macOS shell: a window around a WKWebView, and the `cmm backend`
// process whose JSON lines it relays to the page.
import Cocoa
import WebKit

let smoke = CommandLine.arguments.contains("--smoke")
let env = ProcessInfo.processInfo.environment
// One thin Dart backend per slice: lipo would break the snapshot appended to a Dart exe.
#if arch(arm64)
let helper = "Contents/Helpers/final-arm64"
#else
let helper = "Contents/Helpers/final-x86_64"
#endif

// Drag the installed game as a Finder file URL, even while Settings is active.
final class GameDragIcon: NSImageView, NSDraggingSource {
    let app: URL
    init(app: URL) {
        self.app = app
        super.init(frame: NSRect(x: 16, y: 12, width: 56, height: 56))
        image = NSWorkspace.shared.icon(forFile: app.path)
        imageScaling = .scaleProportionallyUpOrDown
        toolTip = app.path
        setAccessibilityLabel(app.lastPathComponent)
    }
    required init?(coder: NSCoder) { return nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: app as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
}

final class Shell: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate,
                   WKUIDelegate, WKScriptMessageHandler {
    let web = Bundle.main.resourceURL!.appendingPathComponent("web")
    let backend = Process()
    let toBackend = Pipe(), fromBackend = Pipe(), errBackend = Pipe()
    var window: NSWindow!
    var view: WKWebView!
    var loaded = false
    var queued: [String] = []   // JS held back until the page has loaded
    var partial = Data()        // the unfinished last line of backend stdout
    var posted = false          // --smoke: the page has sent its first request
    var steamGuard: Timer?
    var focusing: Timer?        // bringing the game forward
    var hid = false             // the page hid the app, so it may show it again

    func applicationDidFinishLaunching(_ n: Notification) {
        setTheme(UserDefaults.standard.string(forKey: "theme"))   // before the window shows
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "amm")
        cfg.userContentController.add(self, name: "shell")
        // Tab reaches buttons, not only text fields, as in every other app.
        if #available(macOS 12.3, *) { cfg.preferences.tabFocusesLinks = true }
        view = WKWebView(frame: .zero, configuration: cfg)
        view.navigationDelegate = self
        view.uiDelegate = self
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Celestine Client"
        window.contentMinSize = NSSize(width: 800, height: 600)
        // The page's own background (--bg), seen through the view, which else paints white until the page's first frame.
        window.backgroundColor = NSColor(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 28/255, green: 28/255, blue: 28/255, alpha: 1)
                : NSColor(srgbRed: 250/255, green: 250/255, blue: 250/255, alpha: 1)
        }
        view.setValue(false, forKey: "drawsBackground")
        window.contentView = view
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        view.loadFileURL(web.appendingPathComponent("index.html"), allowingReadAccessTo: web)
        startBackend()
        if smoke {
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { exit(1) }
        }
    }

    func startBackend() {
        backend.executableURL = env["FINAL_AMM"].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.bundleURL.appendingPathComponent(helper)
        backend.arguments = ["backend"]
        backend.environment = env.merging(["FINAL_SHELL_PID": String(getpid())]) { $1 }
        backend.standardInput = toBackend
        backend.standardOutput = fromBackend
        backend.standardError = errBackend
        fromBackend.fileHandleForReading.readabilityHandler = { [unowned self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self.feed(d) }
        }
        errBackend.fileHandleForReading.readabilityHandler = { h in   // keep the pipe from filling
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { FileHandle.standardError.write(d) }
        }
        backend.terminationHandler = { [unowned self] p in
            // Let the last stdout chunks arrive first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                if smoke { exit(1) }   // the backend must outlive the smoke test
                if p.terminationStatus == 0 { NSApp.terminate(nil) }
                else { self.run("window.amm.backendDied(\(p.terminationStatus))") }
            }
        }
        do { try backend.run() } catch {
            FileHandle.standardError.write(Data("cannot start \(backend.executableURL!.path): \(error)\n".utf8))
            run("window.amm.backendDied(127)")
        }
    }

    func feed(_ d: Data) {
        partial.append(d)
        while let nl = partial.firstIndex(of: 10) {
            let line = String(decoding: partial[partial.startIndex..<nl], as: UTF8.self)
            partial.removeSubrange(partial.startIndex...nl)
            if line.contains("steamRestart"),
               let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
               message["event"] as? String == "steamRestart" {
                guardSteamRestart()
                continue
            }
            if !line.isEmpty { run("window.amm.receive(\(line))") }  // a JSON object is a JS literal
            if smoke && posted { exit(0) }   // a backend line after the first request: the reply
        }
    }

    func run(_ js: String) {
        if loaded { view.evaluateJavaScript(js) } else { queued.append(js) }
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        loaded = true
        queued.forEach { view.evaluateJavaScript($0) }
        queued = []
    }

    // Brings the game forward, for up to 15 seconds: until it stays there for one, as Steam's window can still take
    // its place. While another app is in front, macOS ignores activate(); opening the running game, as its Dock icon
    // does, works and starts no second one.
    func focusGame() {
        stopSteamGuard()
        focusing?.invalidate()
        var tries = 0, steady = 0
        focusing = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [unowned self] timer in
            let game = NSWorkspace.shared.runningApplications.first {
                $0.executableURL?.lastPathComponent.hasPrefix("ADanceOfFireAnd") ?? false
            }
            tries += 1
            steady = game?.isActive == true ? steady + 1 : 0
            if steady > 2 || tries > 30 {
                timer.invalidate()
                focusing = nil
                if hid { NSApp.hide(nil) }
            } else if steady == 0, let game, game.isFinishedLaunching, let url = game.bundleURL {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
        }
    }

    // Steam, reopened by a job, puts its library over this window once it has signed in, which can take minutes and
    // the player's own typing in Steam's login window. So for 3 minutes, each time a library-sized Steam window that
    // wasn't on screen before appears, this window comes back in front. Steam's small windows (its login, its updater)
    // stay where they are, and so does any other app the player has switched to.
    func guardSteamRestart() {
        stopSteamGuard()
        guard NSApp.isActive, window.isVisible, !window.isMiniaturized else { return }
        var seen = steamWindows()
        let deadline = ProcessInfo.processInfo.systemUptime + 180
        steamGuard = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self, ProcessInfo.processInfo.systemUptime < deadline,
                  self.window.isVisible, !self.window.isMiniaturized, !NSApp.isHidden
            else { timer.invalidate(); return }
            let now = self.steamWindows()
            let fresh = !now.subtracting(seen).isEmpty
            seen.formUnion(now)
            guard fresh else { return }
            if let front = NSWorkspace.shared.frontmostApplication,
               front.processIdentifier != getpid(), !self.isSteam(front) { return }
            NSApp.activate(ignoringOtherApps: true)
            self.window.makeKeyAndOrderFront(nil)
        }
    }

    // Steam's on-screen windows big enough to be its library (its login window is about 700 x 440), by number.
    func steamWindows() -> Set<Int> {
        guard let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        var ids = Set<Int>()
        for info in all {
            guard info[kCGWindowLayer as String] as? Int == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let owner = NSRunningApplication(processIdentifier: pid), isSteam(owner),
                  let b = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: b), bounds.width >= 800, bounds.height >= 500,
                  let n = info[kCGWindowNumber as String] as? Int
            else { continue }
            ids.insert(n)
        }
        return ids
    }

    func isSteam(_ app: NSRunningApplication) -> Bool {
        let id = app.bundleIdentifier?.lowercased()
        return id == "com.valvesoftware.steam" || id == "com.valvesoftware.steam.helper"
            || app.executableURL?.lastPathComponent == "steam_osx"
    }

    func stopSteamGuard() {
        steamGuard?.invalidate()
        steamGuard = nil
    }

    // The title bar's and the page's; nil follows the system.
    func setTheme(_ theme: String?) {
        NSApp.appearance = theme == "theme-light" ? NSAppearance(named: .aqua)
            : theme == "theme-dark" ? NSAppearance(named: .darkAqua) : nil
    }

    // The Dock's and Finder's. Finder keeps a custom icon as the file "Icon\r" in the app, so an update removes it.
    func setIcon(_ name: String) {
        let app = Bundle.main.bundlePath, custom = name != "blue"
        let image = custom ? NSImage(contentsOf: web.appendingPathComponent("icons/\(name).png")) : nil
        if custom && image == nil { return }
        NSApp.applicationIconImage = image
        let known = UserDefaults.standard.string(forKey: "icon") ?? "blue"
        if known == name && FileManager.default.fileExists(atPath: app + "/Icon\r") == custom { return }
        if NSWorkspace.shared.setIcon(image, forFile: app) { UserDefaults.standard.set(name, forKey: "icon") }
    }

    private var inputTray: NSPanel?

    func showInputTray(_ help: [String: String]) {
        inputTray?.close()
        guard let root = help["gamePath"], let screen = window.screen ?? NSScreen.main else { return }
        let app = URL(fileURLWithPath: root).appendingPathComponent("ADanceOfFireAndIce.app")
        guard FileManager.default.fileExists(atPath: app.path) else {
            NSWorkspace.shared.open(app.deletingLastPathComponent())
            return
        }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 410, height: 80),
                            styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = help["title"] ?? "Input Monitoring"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView?.addSubview(GameDragIcon(app: app))
        let hint = NSTextField(wrappingLabelWithString: help["hint"] ?? "")
        hint.frame = NSRect(x: 84, y: 0, width: 310, height: 80)
        let height = hint.cell!.cellSize(forBounds: hint.bounds).height.rounded(.up)
        hint.frame = NSRect(x: 84, y: (80 - height) / 2, width: 310, height: height)
        panel.contentView?.addSubview(hint)
        let area = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.minY + 24))
        inputTray = panel
        panel.orderFrontRegardless()
    }

    func shell(_ what: String) {
        switch what {
        case "theme-light", "theme-dark", "theme-system":
            UserDefaults.standard.set(what, forKey: "theme")
            setTheme(what)
        case _ where what.hasPrefix("icon-"): setIcon(String(what.dropFirst(5)))
        case "focusGame": focusGame()
        case "hide":
            hid = true
            if focusing == nil { NSApp.hide(nil) }   // else once the game is in front
        case "show" where hid:
            hid = false
            NSApp.unhideWithoutActivation()
            window.orderFrontRegardless()
        default: break
        }
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        if m.name == "shell", m.frameInfo.isMainFrame, let help = m.body as? [String: String],
           help["action"] == "inputTray" { return showInputTray(help) }
        if m.name == "shell" { return shell(m.body as? String ?? "") }
        posted = true
        if let s = m.body as? String, backend.isRunning {
            try? toBackend.fileHandleForWriting.write(contentsOf: Data((s + "\n").utf8))
        }
    }

    // Anything outside the web dir (files, folders, steam://, https://) opens in its own app.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = a.request.url else { return decisionHandler(.cancel) }
        if url.isFileURL && url.standardizedFileURL.path.hasPrefix(web.standardizedFileURL.path) {
            return decisionHandler(.allow)
        }
        NSWorkspace.shared.open(url)
        decisionHandler(.cancel)
    }

    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration,
                 for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if let url = a.request.url { NSWorkspace.shared.open(url) }
        return nil
    }

    func webViewDidClose(_ w: WKWebView) { window.close() }   // the page's Quit is window.close()
    func windowWillClose(_ n: Notification) { NSApp.terminate(nil) }

    func applicationWillTerminate(_ n: Notification) {
        guard backend.isRunning else { return }
        backend.terminationHandler = nil
        try? toBackend.fileHandleForWriting.close()
        for _ in 0..<20 where backend.isRunning { usleep(50_000) }
        if backend.isRunning { backend.terminate() }
    }
}

func menu(_ title: String, _ items: [(String, Selector, String)]) -> NSMenuItem {
    let m = NSMenu(title: title)
    items.forEach { m.addItem(withTitle: $0.0, action: $0.1, keyEquivalent: $0.2) }
    let top = NSMenuItem(); top.submenu = m
    return top
}

signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
let shell = Shell()
app.delegate = shell
app.setActivationPolicy(.regular)
let bar = NSMenu()
bar.addItem(menu("Celestine Client", [("Quit Celestine Client", #selector(NSApplication.terminate(_:)), "q")]))
bar.addItem(menu("File", [("Close", #selector(NSWindow.performClose(_:)), "w")]))
bar.addItem(menu("Edit", [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                          ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")]))
app.mainMenu = bar
app.run()
