import Cocoa
import SpriteKit

@MainActor enum SnowIPC {
    static let portalChannel = Notification.Name("com.snowtale.desktop.portal.v2")
    static let configChannel = Notification.Name("com.snowtale.desktop.config.v2")
    private static var lastFlakePortalTime: TimeInterval = 0

    static func postPortal(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        DistributedNotificationCenter.default().postNotificationName(
            portalChannel,
            object: json,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    static func broadcastConfig(action: String = "sync", extra: [String: Any] = [:]) {
        guard !Cfg.isWorkerProcess else { return }
        var dict: [String: Any] = [
            "action": action,
            "targetFlakes": Cfg.targetFlakes,
            "flakeSizeScale": Double(Cfg.flakeSizeScale),
            "windBias": Double(Cfg.windBias),
            "driftDepth": Double(Cfg.driftDepth),
            "snowOnWindows": Cfg.snowOnWindows,
            "snowOnDock": Cfg.snowOnDock,
            "dockHoverDropSnow": Cfg.dockHoverDropSnow,
            "autoClear": Cfg.autoClear,
            "snowballsEnabled": Cfg.snowballsEnabled,
            "dockBuddyEnabled": Cfg.dockBuddyEnabled,
            "buddyCounts": Cfg.buddyCounts,
            "plowStyle": Cfg.plowStyle,
            "plowSpeedScale": Double(Cfg.plowSpeedScale),
            "plowLivePreview": Cfg.plowLivePreview,
            "sweepInterval": Double(Cfg.sweepInterval),
            "garlandsEnabled": Cfg.garlandsEnabled,
            "garlandPreset": Cfg.garlandPreset,
            "garlandTwinkle": Double(Cfg.garlandTwinkle),
            "christmasTreesEnabled": Cfg.christmasTreesEnabled,
            "christmasTreePlacement": Cfg.christmasTreePlacement,
            "showOverFullscreen": Cfg.showOverFullscreen,
            "saveBattery": Cfg.saveBattery,
            "reindeerInterval": Double(Cfg.reindeerInterval),
            "jingle": Cfg.jingle,
            "santaWithReindeer": Cfg.santaWithReindeer
        ]
        for (k, v) in extra { dict[k] = v }
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let json = String(data: data, encoding: .utf8) else { return }
        DistributedNotificationCenter.default().postNotificationName(
            configChannel,
            object: json,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    static func allowRateLimitedFlakePortal() -> Bool {
        let now = CACurrentMediaTime()
        if now - lastFlakePortalTime < 0.045 { return false } // max ~22 cross-screen clumps/flakes per sec
        lastFlakePortalTime = now
        return true
    }
}

extension SnowScene {
    /// Active screens currently participating in dual-screen snow
    var activeClusterScreens: [NSScreen] {
        if Cfg.isWorkerProcess { return NSScreen.screens }
        return Cfg.targetScreens
    }

    func otherScreenContaining(globalPoint gpt: CGPoint) -> NSScreen? {
        let myName = hostScreen.localizedName
        for scr in activeClusterScreens where scr.localizedName != myName {
            if scr.frame.contains(gpt) { return scr }
        }
        return nil
    }

    func screenAbove(localX: CGFloat) -> (screen: NSScreen, targetLocalX: CGFloat)? {
        let myF = hostScreen.frame
        let probe = CGPoint(x: myF.minX + localX, y: myF.maxY + 14)
        if let scr = otherScreenContaining(globalPoint: probe) {
            return (scr, probe.x - scr.frame.minX)
        }
        return nil
    }

    func screenBelow(localX: CGFloat) -> (screen: NSScreen, targetLocalX: CGFloat)? {
        let myF = hostScreen.frame
        let probe = CGPoint(x: myF.minX + localX, y: myF.minY - 14)
        if let scr = otherScreenContaining(globalPoint: probe) {
            return (scr, probe.x - scr.frame.minX)
        }
        return nil
    }

    // MARK: - Outgoing Cross-Screen Drag & Physics Portal

    func checkCrossScreenBuddyDrag() -> Bool {
        guard let b = draggedBuddy else { return false }
        let gMouse = NSEvent.mouseLocation
        guard !hostScreen.frame.contains(gMouse),
              let targetScr = otherScreenContaining(globalPoint: gMouse) else { return false }

        draggedBuddy = nil
        removeParachute(b, floatAway: false)
        if let ln = b.ladderNode { ln.removeFromParent(); b.ladderNode = nil }
        b.root.removeAllActions()
        b.root.removeFromParent()
        if let idx = buddies.firstIndex(where: { $0 === b }) { buddies.remove(at: idx) }
        updateMouseCapture()

        SnowIPC.postPortal([
            "type": "dragBuddy",
            "targetScreen": targetScr.localizedName,
            "kind": b.kind.rawValue,
            "dir": Double(b.dir),
            "offX": Double(buddyDragOffset.x),
            "offY": Double(buddyDragOffset.y),
            "vx": Double(buddyDragVel.dx),
            "vy": Double(buddyDragVel.dy)
        ])
        return true
    }

    func checkCrossScreenSnowballDrag() -> Bool {
        guard let b = dragBall else { return false }
        let gMouse = NSEvent.mouseLocation
        guard !hostScreen.frame.contains(gMouse),
              let targetScr = otherScreenContaining(globalPoint: gMouse) else { return false }

        let oldStack = stack(from: base(of: b))
        let hadSnowman = oldStack.count >= 3 && oldStack.last?.decor != nil
        let radii = oldStack.map { Double($0.r) }

        dragBall = nil
        removeDecor(stackOf: b)
        for part in oldStack {
            part.node.removeFromParent()
            if let idx = balls.firstIndex(where: { $0 === part }) { balls.remove(at: idx) }
        }
        updateMouseCapture()

        SnowIPC.postPortal([
            "type": "dragBall",
            "targetScreen": targetScr.localizedName,
            "radii": radii,
            "snowman": hadSnowman,
            "offX": Double(dragOffset.x),
            "offY": Double(dragOffset.y),
            "vx": Double(dragVel.dx),
            "vy": Double(dragVel.dy)
        ])
        return true
    }

    func tryPortalBuddyUpward(_ b: SnowBuddy) -> Bool {
        guard b.vy > 40, b.y > size.height - 46,
              let (scr, tx) = screenAbove(localX: b.x) else { return false }
        removeBuddyForPortal(b)
        SnowIPC.postPortal([
            "type": "flyBuddy",
            "targetScreen": scr.localizedName,
            "kind": b.kind.rawValue,
            "dir": Double(b.dir),
            "x": Double(tx),
            "y": 28.0,
            "vx": Double(b.vx),
            "vy": Double(max(180, b.vy)),
            "parachute": false
        ])
        return true
    }

    func tryPortalBuddyDownward(_ b: SnowBuddy) -> Bool {
        guard b.vy < -160,
              let (scr, tx) = screenBelow(localX: b.x) else { return false }
        let keepP = b.hasParachute
        removeBuddyForPortal(b)
        SnowIPC.postPortal([
            "type": "flyBuddy",
            "targetScreen": scr.localizedName,
            "kind": b.kind.rawValue,
            "dir": Double(b.dir),
            "x": Double(tx),
            "y": Double(scr.frame.height - 26),
            "vx": Double(b.vx),
            "vy": Double(b.vy),
            "parachute": keepP
        ])
        return true
    }

    private func removeBuddyForPortal(_ b: SnowBuddy) {
        removeParachute(b, floatAway: false)
        if let ln = b.ladderNode { ln.removeFromParent(); b.ladderNode = nil }
        b.root.removeAllActions()
        b.root.removeFromParent()
        if let idx = buddies.firstIndex(where: { $0 === b }) { buddies.remove(at: idx) }
    }

    func tryPortalSnowball(_ b: Snowball) -> Bool {
        guard b.below == nil else { return false }
        if b.vel.dy > 40 && b.y + b.r > size.height - 8,
           let (scr, tx) = screenAbove(localX: b.x) {
            sendFallingSnowballOverIPC(b, to: scr, x: tx, y: b.r + 14)
            return true
        }
        if b.vel.dy < -180 && (b.y - b.r) <= 22,
           let (scr, tx) = screenBelow(localX: b.x) {
            sendFallingSnowballOverIPC(b, to: scr, x: tx, y: scr.frame.height - b.r - 12)
            return true
        }
        return false
    }

    private func sendFallingSnowballOverIPC(_ b: Snowball, to scr: NSScreen, x: CGFloat, y: CGFloat) {
        let oldStack = stack(from: b)
        let hadSnowman = oldStack.count >= 3 && oldStack.last?.decor != nil
        let radii = oldStack.map { Double($0.r) }
        let burst = b.burstOnLand
        let vel = b.vel
        removeDecor(stackOf: b)
        for part in oldStack { part.markedForRemoval = true }

        SnowIPC.postPortal([
            "type": "flyBall",
            "targetScreen": scr.localizedName,
            "radii": radii,
            "snowman": hadSnowman,
            "burst": burst,
            "x": Double(x),
            "y": Double(y),
            "vx": Double(vel.dx),
            "vy": Double(vel.dy)
        ])
    }

    func portalFlakeOrClumpBelow(_ f: Flake, atLocalX lx: CGFloat) {
        guard f.isClump, SnowIPC.allowRateLimitedFlakePortal(),
              let (scr, tx) = screenBelow(localX: lx) else { return }
        guard tx >= 0 && tx <= scr.frame.width else { return }
        SnowIPC.postPortal([
            "type": "clump",
            "targetScreen": scr.localizedName,
            "x": Double(tx),
            "vx": Double(f.vel.dx),
            "vy": Double(min(-70, f.vel.dy * 0.65))
        ])
    }

    // MARK: - Incoming Cross-Screen Portal Receiver

    func handleIncomingPortal(_ msg: [String: Any]) {
        guard let target = msg["targetScreen"] as? String,
              target == hostScreen.localizedName,
              let type = msg["type"] as? String else { return }

        switch type {
        case "dragBuddy":
            guard let kindRaw = msg["kind"] as? Int,
                  let kind = BuddyKind(rawValue: kindRaw) else { return }
            let m = self.localMouse
            let offX = CGFloat((msg["offX"] as? Double) ?? 0)
            let offY = CGFloat((msg["offY"] as? Double) ?? 0)
            let nb = spawnSingleBuddy(kind: kind, nth: 0, animatePop: false)
            nb.prefersDock = false
            nb.windowPile = nil
            nb.wallSide = 0
            nb.falling = false
            nb.dir = CGFloat((msg["dir"] as? Double) ?? 1)
            nb.root.xScale = nb.dir
            nb.x = m.x + offX
            nb.y = m.y + offY
            nb.root.position = CGPoint(x: nb.x, y: nb.y)
            nb.jellyWobbleT = 0.45
            draggedBuddy = nb
            buddyDownPos = CGPoint(x: -9999, y: -9999)
            buddyDragOffset = CGPoint(x: offX, y: offY)
            buddyDragTarget = m
            buddyDragVel = CGVector(dx: (msg["vx"] as? Double) ?? 0, dy: (msg["vy"] as? Double) ?? 0)
            updateMouseCapture()

        case "flyBuddy":
            guard let kindRaw = msg["kind"] as? Int,
                  let kind = BuddyKind(rawValue: kindRaw) else { return }
            let nb = spawnSingleBuddy(kind: kind, nth: 0, animatePop: false)
            nb.prefersDock = false
            nb.windowPile = nil
            nb.wallSide = 0
            nb.falling = true
            nb.dir = CGFloat((msg["dir"] as? Double) ?? 1)
            nb.root.xScale = nb.dir
            nb.x = max(20, min(size.width - 20, CGFloat((msg["x"] as? Double) ?? 100)))
            nb.y = CGFloat((msg["y"] as? Double) ?? 30)
            nb.vx = CGFloat((msg["vx"] as? Double) ?? 0)
            nb.vy = CGFloat((msg["vy"] as? Double) ?? -120)
            nb.jellyWobbleT = 0.45
            if (msg["parachute"] as? Bool) == true {
                nb.hasParachute = true
                let pn = makeParachuteNode()
                nb.root.addChild(pn)
                nb.parachuteNode = pn
            }
            nb.root.position = CGPoint(x: nb.x, y: nb.y)

        case "dragBall":
            guard let radii = msg["radii"] as? [Double], !radii.isEmpty,
                  let bt = ballTex, let st = speckTex else { return }
            let m = self.localMouse
            let offX = CGFloat((msg["offX"] as? Double) ?? 0)
            let offY = CGFloat((msg["offY"] as? Double) ?? 0)
            var newStack: [Snowball] = []
            for (idx, rVal) in radii.enumerated() {
                let r = CGFloat(rVal)
                let nb = Snowball(body: bt, specks: st)
                nb.r = r
                nb.x = m.x + offX
                if idx == 0 {
                    nb.y = m.y + offY
                    nb.dragging = true
                } else {
                    let prev = newStack[idx - 1]
                    nb.below = prev
                    nb.y = prev.y + prev.r + r * 0.82
                }
                nb.node.zPosition = 8.0 + CGFloat(idx) * 0.3
                nb.layout()
                world.addChild(nb.node)
                balls.append(nb)
                newStack.append(nb)
            }
            if (msg["snowman"] as? Bool) == true && newStack.count == 3 {
                makeSnowman(newStack)
            }
            dragBall = newStack.first
            dragOffset = CGPoint(x: offX, y: offY)
            dragTarget = m
            dragVel = CGVector(dx: (msg["vx"] as? Double) ?? 0, dy: (msg["vy"] as? Double) ?? 0)
            updateMouseCapture()

        case "flyBall":
            guard let radii = msg["radii"] as? [Double], !radii.isEmpty,
                  let bt = ballTex, let st = speckTex else { return }
            let clampedX = max(20, min(size.width - 20, CGFloat((msg["x"] as? Double) ?? 100)))
            let startY = CGFloat((msg["y"] as? Double) ?? Double(size.height - 30))
            let vel = CGVector(dx: (msg["vx"] as? Double) ?? 0, dy: (msg["vy"] as? Double) ?? -200)
            let burst = (msg["burst"] as? Bool) ?? false
            var newStack: [Snowball] = []
            for (idx, rVal) in radii.enumerated() {
                let r = CGFloat(rVal)
                let nb = Snowball(body: bt, specks: st)
                nb.r = r
                nb.x = clampedX
                if idx == 0 {
                    nb.y = startY
                    nb.falling = true
                    nb.vel = vel
                    nb.burstOnLand = burst
                    nb.dropStartY = startY
                } else {
                    let prev = newStack[idx - 1]
                    nb.below = prev
                    nb.y = prev.y + prev.r + r * 0.82
                }
                nb.node.zPosition = 6.5 + CGFloat(idx) * 0.3
                nb.layout()
                world.addChild(nb.node)
                balls.append(nb)
                newStack.append(nb)
            }
            if (msg["snowman"] as? Bool) == true && newStack.count == 3 {
                makeSnowman(newStack)
            }

        case "clump":
            guard !hasFullscreenApp, snowfallEnabled else { break }
            let cx = CGFloat((msg["x"] as? Double) ?? 100)
            let vx = CGFloat((msg["vx"] as? Double) ?? 0)
            let vy = CGFloat((msg["vy"] as? Double) ?? -120)
            if flakes.count < Cfg.maxClumps + Cfg.targetFlakes {
                spawnClump(
                    at: CGPoint(x: cx, y: size.height + 6),
                    vel: CGVector(dx: vx, dy: vy),
                    sourceID: -9,
                    canSettle: true,
                    settleBelowY: size.height + 20
                )
            }

        default:
            break
        }
    }
}
