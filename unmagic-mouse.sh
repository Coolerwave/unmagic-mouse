#!/bin/bash
# PodMouse (first version cursor) + start animation. No calibration, no voice.
# Usage: bash podmouse_first.sh
set -e

pkill -x PodMouse 2>/dev/null || true
pkill -x PodRec 2>/dev/null || true

DIR="$HOME/PodMouse"
mkdir -p "$DIR"
cd "$DIR"

cat > main.swift <<'SWIFT_EOF'
import AppKit
import CoreMotion
import ApplicationServices

enum Axis: Int {
    case yaw = 0, pitch = 1, roll = 2
    var name: String {
        switch self {
        case .yaw: return "yaw"
        case .pitch: return "pitch"
        case .roll: return "roll"
        }
    }
}

// One Euro filter: smooth when slow, responsive when fast.
final class OneEuro {
    var minCutoff: Double
    var beta: Double
    let dCutoff = 1.0
    var xPrev: Double? = nil
    var dxPrev = 0.0
    var tPrev = 0.0

    init(minCutoff: Double, beta: Double) {
        self.minCutoff = minCutoff
        self.beta = beta
    }

    func alpha(_ cutoff: Double, _ dt: Double) -> Double {
        let tau = 1.0 / (2.0 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    func filter(_ x: Double, t: Double) -> Double {
        guard let xp = xPrev else {
            xPrev = x
            tPrev = t
            return x
        }
        let dt = max(t - tPrev, 0.001)
        tPrev = t
        let dx = (x - xp) / dt
        let ad = alpha(dCutoff, dt)
        dxPrev = ad * dx + (1.0 - ad) * dxPrev
        let cutoff = minCutoff + beta * abs(dxPrev)
        let a = alpha(cutoff, dt)
        let r = a * x + (1.0 - a) * xp
        xPrev = r
        return r
    }

    func reset() {
        xPrev = nil
        dxPrev = 0
    }
}

// Dark card at the top of the screen.
final class HUD {
    private var panel: NSPanel?
    private var glyph: CALayer?
    private var titleField: NSTextField?
    private var subField: NSTextField?
    private var dots: [CALayer] = []
    private var redDot: CALayer?
    private var hideWork: DispatchWorkItem?
    private let w: CGFloat = 340
    private let h: CGFloat = 250

    // anim: 1 turn upright, 2 searching glow (lying), 3 pointing, 6 lying still
    func present(anim: Int, step: Int, title: String, subtitle: String, autoHide: Double?) {
        hideWork?.cancel()
        hideWork = nil
        if panel == nil { build() }
        titleField?.stringValue = title
        subField?.stringValue = subtitle
        for (i, d) in dots.enumerated() {
            d.backgroundColor = NSColor(white: 1.0, alpha: (step < 0 || i == step) ? 1.0 : 0.3).cgColor
        }
        redDot?.isHidden = (anim != 3)
        animate(anim)
        if let a = autoHide {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + a, execute: work)
        }
    }

    private func build() {
        guard let screen = NSScreen.main else { return }
        let vis = screen.visibleFrame
        let rect = NSRect(x: screen.frame.midX - w / 2, y: vis.maxY - h - 12, width: w, height: h)
        let p = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let bg = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(white: 0.09, alpha: 0.95).cgColor
        bg.layer?.cornerRadius = 34
        bg.layer?.masksToBounds = true
        bg.layer?.borderWidth = 1
        bg.layer?.borderColor = NSColor(white: 1.0, alpha: 0.10).cgColor
        p.contentView = bg
        guard let root = bg.layer else { return }

        let g = CALayer()
        g.bounds = CGRect(x: 0, y: 0, width: 64, height: 84)
        g.position = CGPoint(x: w / 2, y: 166)
        g.backgroundColor = NSColor.white.cgColor
        g.cornerRadius = 22
        root.addSublayer(g)
        glyph = g

        dots = []
        for i in 0..<3 {
            let d = CALayer()
            d.frame = CGRect(x: w / 2 - 39 + CGFloat(i) * 28, y: 102, width: 22, height: 4)
            d.cornerRadius = 2
            d.backgroundColor = NSColor(white: 1.0, alpha: 0.3).cgColor
            root.addSublayer(d)
            dots.append(d)
        }

        let rd = CALayer()
        rd.frame = CGRect(x: w / 2 - 54, y: 72, width: 8, height: 8)
        rd.cornerRadius = 4
        rd.backgroundColor = NSColor.systemRed.cgColor
        rd.isHidden = true
        root.addSublayer(rd)
        redDot = rd

        let t = NSTextField(labelWithString: "")
        t.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        t.alignment = .center
        t.textColor = NSColor.white
        t.frame = NSRect(x: 12, y: 64, width: w - 24, height: 24)
        bg.addSubview(t)
        titleField = t

        let st = NSTextField(labelWithString: "")
        st.font = NSFont.systemFont(ofSize: 12.5)
        st.alignment = .center
        st.textColor = NSColor(white: 1.0, alpha: 0.6)
        st.frame = NSRect(x: 12, y: 40, width: w - 24, height: 18)
        bg.addSubview(st)
        subField = st

        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            p.animator().alphaValue = 1
        }, completionHandler: {
            p.alphaValue = 1
        })
        panel = p
    }

    private func animate(_ anim: Int) {
        guard let g = glyph else { return }
        g.removeAllAnimations()
        redDot?.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        g.transform = (anim == 2 || anim == 6) ? CATransform3DMakeRotation(-CGFloat.pi / 2, 0, 0, 1) : CATransform3DIdentity
        CATransaction.commit()
        if anim == 1 {
            let rot = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            rot.values = [-Double.pi / 2, -Double.pi / 2, 0.0, 0.0]
            rot.keyTimes = [0, 0.2, 0.75, 1]
            rot.timingFunctions = [CAMediaTimingFunction(name: .linear),
                                   CAMediaTimingFunction(name: .easeInEaseOut),
                                   CAMediaTimingFunction(name: .linear)]
            rot.duration = 2.6
            g.add(rot, forKey: "rot")
        } else if anim == 2 {
            let glow = CABasicAnimation(keyPath: "opacity")
            glow.fromValue = 1.0
            glow.toValue = 0.45
            glow.duration = 0.9
            glow.autoreverses = true
            glow.repeatCount = .infinity
            g.add(glow, forKey: "glow")
        } else if anim == 3, let rd = redDot {
            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [0.7, 1.08, 1.0]
            pop.keyTimes = [0, 0.6, 1]
            pop.duration = 0.45
            g.add(pop, forKey: "pop")
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1.0
            pulse.toValue = 0.25
            pulse.duration = 0.8
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            rd.add(pulse, forKey: "pulse")
        }
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        guard let p = panel else { return }
        panel = nil
        glyph = nil
        titleField = nil
        subField = nil
        dots = []
        redDot = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            p.animator().alphaValue = 0
        }, completionHandler: {
            p.orderOut(nil)
        })
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, CMHeadphoneMotionManagerDelegate {
    let manager = CMHeadphoneMotionManager()
    let defaults = UserDefaults.standard
    let hud = HUD()
    var statusItem: NSStatusItem!
    var axItem = NSMenuItem()
    var enabledItem = NSMenuItem()
    var xItem = NSMenuItem()
    var yItem = NSMenuItem()
    var invXItem = NSMenuItem()
    var invYItem = NSMenuItem()
    var rangeItem = NSMenuItem()
    var smoothItem = NSMenuItem()
    var clickItem = NSMenuItem()

    let ranges: [Double] = [20, 30, 45]
    let rangeNames = ["small (20 deg)", "medium (30 deg)", "large (45 deg)"]
    let smoothCutoffs: [Double] = [3.0, 1.5, 0.7]
    let smoothNames = ["low", "medium", "high"]
    let clickThr: [Double] = [0, 2.2, 3.0, 4.0]
    let clickNames = ["off", "more sensitive", "normal", "less sensitive"]

    var enabled = true
    var reference: CMAttitude? = nil
    var recenterTime = 0.0
    var lastClick = 0.0
    var holdUntil = 0.0
    var history: [(Double, CGPoint)] = []
    var prevW: [Double]? = nil
    var dwHist: [Double] = []
    var lastWall = 0.0
    var flashUntil = 0.0
    var flowActive = false
    var flowGen = 0
    let fx = OneEuro(minCutoff: 1.5, beta: 0.03)
    let fy = OneEuro(minCutoff: 1.5, beta: 0.03)

    var xAxis: Int { get { defaults.integer(forKey: "xAxis") } set { defaults.set(newValue, forKey: "xAxis") } }
    var yAxis: Int { get { defaults.integer(forKey: "yAxis") } set { defaults.set(newValue, forKey: "yAxis") } }
    var invX: Bool { get { defaults.bool(forKey: "invX") } set { defaults.set(newValue, forKey: "invX") } }
    var invY: Bool { get { defaults.bool(forKey: "invY") } set { defaults.set(newValue, forKey: "invY") } }
    var rangeIdx: Int { get { defaults.integer(forKey: "rangeIdx") } set { defaults.set(newValue, forKey: "rangeIdx") } }
    var smoothIdx: Int { get { defaults.integer(forKey: "smoothIdx") } set { defaults.set(newValue, forKey: "smoothIdx") } }
    var clickIdx: Int { get { defaults.integer(forKey: "clickKnock2") } set { defaults.set(newValue, forKey: "clickKnock2") } }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [
            "xAxis": 0, "yAxis": 1, "invX": false, "invY": true,
            "rangeIdx": 1, "smoothIdx": 1, "clickKnock2": 0
        ])
        if rangeIdx >= ranges.count { rangeIdx = 1 }
        if smoothIdx >= smoothCutoffs.count { smoothIdx = 1 }

        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)

        buildMenu()
        applySmoothing()

        manager.delegate = self
        manager.startDeviceMotionUpdates(to: OperationQueue.main) { [weak self] motion, error in
            guard let self = self, let m = motion, error == nil else { return }
            self.handle(m)
        }
        hud.present(anim: 2, step: 0, title: "Looking for your AirPods\u{2026}", subtitle: "Open the case, both AirPods inside", autoHide: 30)
    }

    func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "\u{1F3A7}"
        let menu = NSMenu()

        axItem = NSMenuItem(title: "", action: #selector(openAX), keyEquivalent: "")
        enabledItem = NSMenuItem(title: "", action: #selector(toggleEnabled), keyEquivalent: "")
        let recenterItem = NSMenuItem(title: "Recenter (hold the case, then click this)", action: #selector(recenter), keyEquivalent: "")
        xItem = NSMenuItem(title: "", action: #selector(cycleX), keyEquivalent: "")
        yItem = NSMenuItem(title: "", action: #selector(cycleY), keyEquivalent: "")
        invXItem = NSMenuItem(title: "", action: #selector(toggleInvX), keyEquivalent: "")
        invYItem = NSMenuItem(title: "", action: #selector(toggleInvY), keyEquivalent: "")
        rangeItem = NSMenuItem(title: "", action: #selector(cycleRange), keyEquivalent: "")
        smoothItem = NSMenuItem(title: "", action: #selector(cycleSmooth), keyEquivalent: "")
        clickItem = NSMenuItem(title: "", action: #selector(cycleClick), keyEquivalent: "")
        let replayItem = NSMenuItem(title: "Replay start animation", action: #selector(startFlow), keyEquivalent: "")
        let quitItem = NSMenuItem(title: "Quit PodMouse", action: #selector(quit), keyEquivalent: "q")

        let items: [NSMenuItem] = [axItem, enabledItem, recenterItem, NSMenuItem.separator(),
                                   xItem, yItem, invXItem, invYItem, NSMenuItem.separator(),
                                   rangeItem, smoothItem, clickItem, NSMenuItem.separator(), replayItem, quitItem]
        for item in items {
            item.target = self
            menu.addItem(item)
        }
        menu.delegate = self
        statusItem.menu = menu
        refreshTitles()
    }

    func menuWillOpen(_ menu: NSMenu) { refreshTitles() }

    func refreshTitles() {
        axItem.title = AXIsProcessTrusted() ? "Accessibility: OK" : "Accessibility: NOT GRANTED (click to open settings)"
        enabledItem.title = enabled ? "Pause" : "Resume"
        xItem.title = "Left/right uses: \(Axis(rawValue: xAxis)?.name ?? "?") (click to change)"
        yItem.title = "Up/down uses: \(Axis(rawValue: yAxis)?.name ?? "?") (click to change)"
        invXItem.title = "Invert left/right: \(invX ? "on" : "off")"
        invYItem.title = "Invert up/down: \(invY ? "on" : "off")"
        rangeItem.title = "Tilt range: \(rangeNames[rangeIdx])"
        smoothItem.title = "Smoothing: \(smoothNames[smoothIdx])"
        clickItem.title = "Click by sharp tap/flick: \(clickNames[clickIdx])"
    }

    func applySmoothing() {
        fx.minCutoff = smoothCutoffs[smoothIdx]
        fy.minCutoff = smoothCutoffs[smoothIdx]
    }

    @objc func openAX() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc func toggleEnabled() { enabled.toggle(); recenter(); refreshTitles() }
    @objc func recenter() { reference = nil; fx.reset(); fy.reset(); history.removeAll() }
    @objc func cycleX() { xAxis = (xAxis + 1) % 3; recenter(); refreshTitles() }
    @objc func cycleY() { yAxis = (yAxis + 1) % 3; recenter(); refreshTitles() }
    @objc func toggleInvX() { invX.toggle(); refreshTitles() }
    @objc func toggleInvY() { invY.toggle(); refreshTitles() }
    @objc func cycleRange() { rangeIdx = (rangeIdx + 1) % ranges.count; refreshTitles() }
    @objc func cycleSmooth() { smoothIdx = (smoothIdx + 1) % smoothCutoffs.count; applySmoothing(); refreshTitles() }
    @objc func cycleClick() { clickIdx = (clickIdx + 1) % clickThr.count; refreshTitles() }
    @objc func quit() { manager.stopDeviceMotionUpdates(); NSApp.terminate(nil) }

    @objc func startFlow() {
        flowGen += 1
        let gen = flowGen
        flowActive = true
        hud.present(anim: 6, step: 1, title: "Keep the lid open", subtitle: "Closing it puts the AirPod to sleep", autoHide: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self = self, self.flowGen == gen else { return }
            self.hud.present(anim: 1, step: 2, title: "Turn it upright", subtitle: "A quarter turn, light facing you", autoHide: nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.2) { [weak self] in
            guard let self = self, self.flowGen == gen else { return }
            self.flowActive = false
            self.recenter()
            self.hud.present(anim: 3, step: -1, title: "Pointing", subtitle: "Pointing starts from where you hold it", autoHide: 3.0)
        }
    }

    func move(to p: CGPoint) {
        CGWarpMouseCursorPosition(p)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    func click(at p: CGPoint) {
        move(to: p)
        for t in [CGEventType.leftMouseDown, CGEventType.leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
    }

    func median(_ xs: [Double]) -> Double {
        if xs.isEmpty { return 0 }
        let s = xs.sorted()
        return s[s.count / 2]
    }

    func handle(_ m: CMDeviceMotion) {
        let now = m.timestamp
        let wall = CFAbsoluteTimeGetCurrent()
        if lastWall == 0 || wall - lastWall > 2.0 {
            recenter()
            prevW = nil
            dwHist.removeAll()
            startFlow()
        }
        lastWall = wall

        // sharp tap / flick detector (validated on recordings)
        let r = m.rotationRate
        let w = [r.x, r.y, r.z]
        var dw = 0.0
        if let p = prevW {
            let a = w[0] - p[0], b = w[1] - p[1], c = w[2] - p[2]
            dw = (a * a + b * b + c * c).squareRoot()
        }
        prevW = w
        let base = median(dwHist)
        dwHist.append(dw)
        if dwHist.count > 25 { dwHist.removeFirst() }

        if flowActive { return }
        guard enabled else { return }
        guard let cur = m.attitude.copy() as? CMAttitude else { return }

        guard let ref = reference else {
            reference = cur.copy() as? CMAttitude
            recenterTime = now
            return
        }
        cur.multiply(byInverseOf: ref)

        let deg = [cur.yaw, cur.pitch, cur.roll].map { $0 * 180.0 / Double.pi }
        var ax = deg[xAxis] * (invX ? -1.0 : 1.0)
        var ay = deg[yAxis] * (invY ? -1.0 : 1.0)
        ax = fx.filter(ax, t: now)
        ay = fy.filter(ay, t: now)

        let range = ranges[rangeIdx]
        let nx = max(-1.0, min(1.0, ax / range))
        let ny = max(-1.0, min(1.0, ay / (range * 0.6)))
        let bnd = CGDisplayBounds(CGMainDisplayID())
        let p = CGPoint(x: bnd.midX + CGFloat(nx) * bnd.width / 2.0 * 0.999,
                        y: bnd.midY + CGFloat(ny) * bnd.height / 2.0 * 0.999)

        history.append((now, p))
        history.removeAll { now - $0.0 > 0.6 }

        let thr = clickThr[clickIdx]
        if thr > 0 && now - lastClick > 0.5 && now - recenterTime > 1.0 && dw > thr && dw > 4.0 * max(base, 0.05) {
            lastClick = now
            holdUntil = now + 0.35
            let target = history.last(where: { now - $0.0 >= 0.2 })?.1 ?? history.first?.1 ?? p
            click(at: target)
            flashUntil = wall + 0.8
            statusItem.button?.title = String(format: "\u{1F5B1} %.1f", dw)
            return
        }
        if wall > flashUntil && statusItem.button?.title != "\u{1F3A7}" {
            statusItem.button?.title = "\u{1F3A7}"
        }

        if now < holdUntil { return }
        move(to: p)
    }

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        statusItem.button?.title = "\u{1F3A7}"
        recenter()
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        flowGen += 1
        flowActive = false
        hud.present(anim: 2, step: 0, title: "Looking for your AirPods\u{2026}", subtitle: "Open the case, both AirPods inside", autoHide: 30)
        statusItem.button?.title = "\u{1F3A7}\u{26A0}\u{FE0F}"
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
SWIFT_EOF

cat > Info.plist <<'PLIST_EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.podmouse</string>
    <key>CFBundleName</key><string>PodMouse</string>
    <key>CFBundleExecutable</key><string>PodMouse</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>1.1</string>
    <key>LSUIElement</key><true/>
    <key>NSMotionUsageDescription</key>
    <string>PodMouse reads AirPods motion data to move the cursor.</string>
</dict>
</plist>
PLIST_EOF

APP="PodMouse.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"

echo "Building..."
swiftc -O -o "$APP/Contents/MacOS/PodMouse" main.swift -framework AppKit -framework CoreMotion -framework ApplicationServices
codesign --force --sign - "$APP"
tccutil reset Accessibility local.podmouse >/dev/null 2>&1 || true

echo
echo "PodMouse (first version) is starting."
echo "1) Turn PodMouse ON in Accessibility when macOS asks."
echo "2) Restart it:  pkill -x PodMouse; open -n ~/PodMouse/PodMouse.app"
echo "3) Open the case, hold it how you like. The cursor starts from where you hold it."
open -n "$APP"
