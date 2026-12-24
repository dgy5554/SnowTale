import Cocoa
import SpriteKit

extension SnowScene {
    var allPeerScenes: [SnowScene] {
        guard let del = NSApp.delegate as? AppDelegate else { return [] }
        return del.allScenes.filter { $0 !== self }
    }

    func globalPoint(fromLocal pt: CGPoint) -> CGPoint {
        let f = hostScreen.frame
        return CGPoint(x: f.minX + pt.x, y: f.minY + pt.y)
    }

    func localPoint(fromGlobal gpt: CGPoint) -> CGPoint {
        let f = hostScreen.frame
        return CGPoint(x: gpt.x - f.minX, y: gpt.y - f.minY)
    }

    /// Find the scene whose screen contains a global Cocoa point
    func peerSceneContaining(globalPoint gpt: CGPoint) -> SnowScene? {
        for peer in allPeerScenes {
            if peer.hostScreen.frame.contains(gpt) {
                return peer
            }
        }
        return nil
    }

    /// Find a screen directly above this screen at the given local X
    func peerSceneAbove(localX: CGFloat) -> (scene: SnowScene, peerLocalX: CGFloat)? {
        let myF = hostScreen.frame
        let probe = CGPoint(x: myF.minX + localX, y: myF.maxY + 12)
        if let peer = peerSceneContaining(globalPoint: probe) {
            return (peer, probe.x - peer.hostScreen.frame.minX)
        }
        return nil
    }

    /// Find a screen directly below this screen at the given local X
    func peerSceneBelow(localX: CGFloat) -> (scene: SnowScene, peerLocalX: CGFloat)? {
        let myF = hostScreen.frame
        let probe = CGPoint(x: myF.minX + localX, y: myF.minY - 12)
        if let peer = peerSceneContaining(globalPoint: probe) {
            return (peer, probe.x - peer.hostScreen.frame.minX)
        }
        return nil
    }

    // MARK: - 1. Cross-Screen Mouse Drag Handoff (Buddy & Snowball / Snowman)

    func checkCrossScreenBuddyDrag() -> Bool {
        guard let b = draggedBuddy else { return false }
        let gMouse = NSEvent.mouseLocation
        guard !hostScreen.frame.contains(gMouse),
              let peer = peerSceneContaining(globalPoint: gMouse) else { return false }

        // Remove from current scene
        draggedBuddy = nil
        removeParachute(b, floatAway: false)
        if let ln = b.ladderNode { ln.removeFromParent(); b.ladderNode = nil }
        b.root.removeAllActions()
        b.root.removeFromParent()
        if let idx = buddies.firstIndex(where: { $0 === b }) {
            buddies.remove(at: idx)
        }

        // Spawn identical buddy in peer scene attached to live mouse drag
        let pLocal = peer.localPoint(fromGlobal: gMouse)
        let nb = peer.spawnSingleBuddy(kind: b.kind, nth: 0, animatePop: false)
        nb.prefersDock = false
        nb.windowPile = nil
        nb.wallSide = 0
        nb.falling = false
        nb.dir = b.dir
        nb.root.xScale = b.dir
        nb.x = pLocal.x + buddyDragOffset.x
        nb.y = pLocal.y + buddyDragOffset.y
        nb.root.position = CGPoint(x: nb.x, y: nb.y)
        nb.jellyWobbleT = 0.45

        peer.draggedBuddy = nb
        peer.buddyDownPos = CGPoint(x: -9999, y: -9999) // ensure release counts as drag, not tap
        peer.buddyDragOffset = buddyDragOffset
        peer.buddyDragTarget = pLocal
        peer.buddyDragVel = buddyDragVel
        peer.updateMouseCapture()
        updateMouseCapture()
        return true
    }

    func checkCrossScreenSnowballDrag() -> Bool {
        guard let b = dragBall else { return false }
        let gMouse = NSEvent.mouseLocation
        guard !hostScreen.frame.contains(gMouse),
              let peer = peerSceneContaining(globalPoint: gMouse),
              let bt = peer.ballTex, let st = peer.speckTex else { return false }

        let oldStack = stack(from: base(of: b))
        let hadSnowman = oldStack.count >= 3 && oldStack.last?.decor != nil
        let radii = oldStack.map { $0.r }

        dragBall = nil
        removeDecor(stackOf: b)
        for part in oldStack {
            part.node.removeFromParent()
            if let idx = balls.firstIndex(where: { $0 === part }) {
                balls.remove(at: idx)
            }
        }

        let pLocal = peer.localPoint(fromGlobal: gMouse)
        var newStack: [Snowball] = []
        for (idx, r) in radii.enumerated() {
            let nb = Snowball(body: bt, specks: st)
            nb.r = r
            nb.x = pLocal.x + dragOffset.x
            if idx == 0 {
                nb.y = pLocal.y + dragOffset.y
                nb.dragging = true
            } else {
                let prev = newStack[idx - 1]
                nb.below = prev
                nb.y = prev.y + prev.r + r * 0.82
            }
            nb.node.zPosition = 8.0 + CGFloat(idx) * 0.3
            nb.layout()
            peer.world.addChild(nb.node)
            peer.balls.append(nb)
            newStack.append(nb)
        }
        if hadSnowman && newStack.count == 3 {
            peer.makeSnowman(newStack)
        }

        peer.dragBall = newStack.first
        peer.dragOffset = dragOffset
        peer.dragTarget = pLocal
        peer.dragVel = dragVel
        peer.updateMouseCapture()
        updateMouseCapture()
        return true
    }

    // MARK: - 2. Cross-Screen Freefall & Upward Throw Portal (Buddy & Snowball / Snowman)

    func tryPortalBuddyUpward(_ b: SnowBuddy) -> Bool {
        guard b.vy > 40, b.y > size.height - 46,
              let (peer, px) = peerSceneAbove(localX: b.x) else { return false }
        transferFlyingBuddy(b, to: peer, x: px, y: 26, vx: b.vx, vy: max(180, b.vy), keepParachute: false)
        return true
    }

    func tryPortalBuddyDownward(_ b: SnowBuddy) -> Bool {
        guard b.vy < -160,
              let (peer, px) = peerSceneBelow(localX: b.x) else { return false }
        transferFlyingBuddy(b, to: peer, x: px, y: peer.size.height - 24, vx: b.vx, vy: b.vy, keepParachute: b.hasParachute)
        return true
    }

    private func transferFlyingBuddy(_ b: SnowBuddy, to peer: SnowScene, x: CGFloat, y: CGFloat, vx: CGFloat, vy: CGFloat, keepParachute: Bool) {
        removeParachute(b, floatAway: false)
        if let ln = b.ladderNode { ln.removeFromParent(); b.ladderNode = nil }
        b.root.removeAllActions()
        b.root.removeFromParent()
        if let idx = buddies.firstIndex(where: { $0 === b }) {
            buddies.remove(at: idx)
        }

        let nb = peer.spawnSingleBuddy(kind: b.kind, nth: 0, animatePop: false)
        nb.prefersDock = false
        nb.windowPile = nil
        nb.wallSide = 0
        nb.falling = true
        nb.dir = b.dir
        nb.root.xScale = b.dir
        nb.x = max(20, min(peer.size.width - 20, x))
        nb.y = y
        nb.vx = vx
        nb.vy = vy
        nb.jellyWobbleT = 0.45
        if keepParachute {
            nb.hasParachute = true
            let pn = peer.makeParachuteNode()
            nb.root.addChild(pn)
            nb.parachuteNode = pn
        }
        nb.root.position = CGPoint(x: nb.x, y: nb.y)
    }

    func tryPortalSnowball(_ b: Snowball) -> Bool {
        guard b.below == nil else { return false }
        // Upward throw into upper monitor
        if b.vel.dy > 40 && b.y + b.r > size.height - 8,
           let (peer, px) = peerSceneAbove(localX: b.x) {
            transferFallingSnowballStack(b, to: peer, x: px, y: b.r + 14, vel: b.vel)
            return true
        }
        // Downward plunge into lower monitor when reaching the bottom seam
        if b.vel.dy < -180 && (b.y - b.r) <= 22,
           let (peer, px) = peerSceneBelow(localX: b.x) {
            transferFallingSnowballStack(b, to: peer, x: px, y: peer.size.height - b.r - 10, vel: b.vel)
            return true
        }
        return false
    }

    private func transferFallingSnowballStack(_ b: Snowball, to peer: SnowScene, x: CGFloat, y: CGFloat, vel: CGVector) {
        guard let bt = peer.ballTex, let st = peer.speckTex else { return }
        let oldStack = stack(from: b)
        let hadSnowman = oldStack.count >= 3 && oldStack.last?.decor != nil
        let radii = oldStack.map { $0.r }
        let burst = b.burstOnLand

        removeDecor(stackOf: b)
        for part in oldStack {
            part.markedForRemoval = true
        }

        var newStack: [Snowball] = []
        let clampedX = max(20, min(peer.size.width - 20, x))
        for (idx, r) in radii.enumerated() {
            let nb = Snowball(body: bt, specks: st)
            nb.r = r
            nb.x = clampedX
            if idx == 0 {
                nb.y = y
                nb.falling = true
                nb.vel = vel
                nb.burstOnLand = burst
                nb.dropStartY = y
            } else {
                let prev = newStack[idx - 1]
                nb.below = prev
                nb.y = prev.y + prev.r + r * 0.82
            }
            nb.node.zPosition = 6.5 + CGFloat(idx) * 0.3
            nb.layout()
            peer.world.addChild(nb.node)
            peer.balls.append(nb)
            newStack.append(nb)
        }
        if hadSnowman && newStack.count == 3 {
            peer.makeSnowman(newStack)
        }
    }

    // MARK: - 3. Cross-Screen Falling Flakes & Plow Clump Waterfall

    func portalFlakeOrClumpBelow(_ f: Flake, atLocalX lx: CGFloat) {
        guard let (peer, px) = peerSceneBelow(localX: lx),
              !peer.hasFullscreenApp, peer.snowfallEnabled else { return }
        guard px >= -20 && px <= peer.size.width + 20 else { return }

        if f.isClump {
            if peer.flakes.count < Cfg.maxClumps + Cfg.targetFlakes {
                peer.spawnClump(
                    at: CGPoint(x: px, y: peer.size.height + 6),
                    vel: CGVector(dx: f.vel.dx, dy: min(-60, f.vel.dy * 0.65)),
                    sourceID: -9,
                    canSettle: true,
                    settleBelowY: peer.size.height + 20,
                    discardOnLanding: f.discardOnLanding
                )
            }
        } else if peer.flakes.filter({ !$0.isClump }).count < Int(Double(Cfg.effectiveTargetFlakes) * 1.18) {
            peer.spawnPortalFlake(from: f, x: px)
        }
    }

    func spawnPortalFlake(from src: Flake, x: CGFloat) {
        let nf = obtain()
        nf.isClump = false
        nf.canSettle = false
        nf.settleBelowY = .greatestFiniteMagnitude
        nf.discardOnLanding = false
        nf.inFront = src.inFront
        nf.size = src.size
        nf.vel = src.vel
        nf.swayAmp = src.swayAmp
        nf.swayFreq = src.swayFreq
        nf.phase = src.phase
        nf.windFactor = src.windFactor
        nf.sparkle = src.sparkle
        nf.node.texture = nf.sparkle ? sparkleTex : tex
        nf.node.zRotation = src.node.zRotation
        nf.baseAlpha = src.baseAlpha
        nf.baseVisualSize = src.baseVisualSize
        nf.node.zPosition = src.node.zPosition
        let sy = size.height + 6
        nf.node.position = CGPoint(x: x, y: sy)
        applyVerticalFade(to: nf, atY: sy)
    }
}
