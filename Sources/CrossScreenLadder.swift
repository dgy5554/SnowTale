import Cocoa
import SpriteKit

// MARK: - 跨屏长梯：上下相邻的两块屏之间放下一把圣诞长梯，小伙伴沿着它爬到另一块屏
//
// 两块屏由两个进程各自渲染，所以梯子由两边各画半截、在交界处对齐：
//   下屏画整段梯身（地面 → 屏幕顶边），上屏画从底边探出来的梯头。
// 握手：出发方 ladderAsk → 对方确认能接人后放下自己那半截并回 ladderOK → 出发方放梯、小伙伴开爬；
//       越过交界处时发 climb 交接，出发方爬完后发 ladderEnd，两边各自收梯。

@MainActor final class CrossLadder {
    let node: SKNode
    let x: CGFloat
    let peer: String
    let isSource: Bool
    let isSlide: Bool          // 冰滑梯（只往下）
    let track: SlideTrack?     // 滑道，仅下屏有
    var age: CGFloat = 0
    var ended: Bool

    init(node: SKNode, x: CGFloat, peer: String, isSource: Bool, isSlide: Bool = false, track: SlideTrack? = nil) {
        self.node = node; self.x = x; self.peer = peer; self.isSource = isSource
        self.isSlide = isSlide; self.track = track
        ended = isSource
    }
}

struct CrossClimb {
    enum Phase { case walk, climb, glide }
    var phase: Phase
    let x: CGFloat
    let up: Bool
    let arriving: Bool
    let peer: String
    var handed = false
    var s: CGFloat = 0      // 滑梯：已滑过的弧长
    var v: CGFloat = 0      // 滑梯：当前速度
}

struct CrossLadderAsk {
    let x: CGFloat
    let up: Bool
    let slide: Bool
    let peer: String
    let count: Int
    let deadline: CGFloat
}

@MainActor enum LadderArt {
    static let tileH: CGFloat = 56
    static let tileW: CGFloat = 34
    static let halfW: CGFloat = 8.5

    static let tile = texture(CGSize(width: tileW, height: tileH)) { ctx in
        let cx = tileW / 2
        ctx.setLineCap(.butt)
        ctx.setStrokeColor(CGColor(red: 0.86, green: 0.62, blue: 0.34, alpha: 1))
        ctx.setLineWidth(2.6)
        for i in 0..<4 {
            let y = 7 + CGFloat(i) * 14
            ctx.move(to: CGPoint(x: cx - halfW, y: y)); ctx.addLine(to: CGPoint(x: cx + halfW, y: y))
        }
        ctx.strokePath()
        ctx.setStrokeColor(CGColor(red: 0.62, green: 0.36, blue: 0.16, alpha: 1))
        ctx.setLineWidth(3.2)
        for s in [-1.0, 1.0] as [CGFloat] {
            ctx.move(to: CGPoint(x: cx + s * halfW, y: 0)); ctx.addLine(to: CGPoint(x: cx + s * halfW, y: tileH))
        }
        ctx.strokePath()
        // 松枝一个周期正好等于一节梯身，上下拼接无缝
        ctx.setStrokeColor(CGColor(red: 0.14, green: 0.48, blue: 0.24, alpha: 0.95))
        ctx.setLineWidth(2.4)
        for s in [-1.0, 1.0] as [CGFloat] {
            for i in 0...28 {
                let y = tileH * CGFloat(i) / 28
                let p = CGPoint(x: cx + s * halfW + sin(y / tileH * .pi * 2) * 2.4 * s, y: y)
                if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
            }
        }
        ctx.strokePath()
        let red = CGColor(red: 0.90, green: 0.16, blue: 0.22, alpha: 1)
        let gold = CGColor(red: 0.98, green: 0.84, blue: 0.32, alpha: 1)
        for (s, y, c) in [(-1, 14, red), (1, 28, gold), (-1, 42, gold), (1, 50, red)] as [(CGFloat, CGFloat, CGColor)] {
            let p = CGPoint(x: cx + s * (halfW + 1), y: y)
            ctx.setFillColor(c.copy(alpha: 0.28)!)
            ctx.fillEllipse(in: CGRect(x: p.x - 4.4, y: p.y - 4.4, width: 8.8, height: 8.8))
            ctx.setFillColor(c)
            ctx.fillEllipse(in: CGRect(x: p.x - 2.1, y: p.y - 2.1, width: 4.2, height: 4.2))
        }
    }

    static let bow = texture(CGSize(width: 26, height: 16)) { ctx in
        ctx.setFillColor(CGColor(red: 0.14, green: 0.48, blue: 0.24, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 3, y: 2, width: 20, height: 8))
        ctx.setFillColor(CGColor(red: 0.90, green: 0.16, blue: 0.22, alpha: 1))
        for s in [-1.0, 1.0] as [CGFloat] {
            ctx.move(to: CGPoint(x: 13, y: 8))
            ctx.addLine(to: CGPoint(x: 13 + s * 10, y: 14)); ctx.addLine(to: CGPoint(x: 13 + s * 10, y: 3))
            ctx.closePath()
        }
        ctx.fillPath()
        ctx.setFillColor(CGColor(red: 0.98, green: 0.84, blue: 0.32, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 10, y: 5, width: 6, height: 6))
    }

    static func texture(_ size: CGSize, _ draw: @escaping (CGContext) -> Void) -> SKTexture {
        let k: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: Int(size.width * k), height: Int(size.height * k),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return SKTexture() }
        ctx.scaleBy(x: k, y: k)
        draw(ctx)
        return ctx.makeImage().map { SKTexture(cgImage: $0) } ?? SKTexture()
    }
}

extension SnowScene {
    static let ladderHeadH: CGFloat = 90        // 上屏探出的梯头高度，比默认积雪略高
    private static let climbSpeed: CGFloat = 118
    private static let buddyH: CGFloat = 52     // 交接时两边同时显示的重叠高度，略高于小伙伴身高

    // MARK: 相邻屏

    /// 上（下）边紧挨着的另一块屏
    func ladderPeer(up: Bool) -> NSScreen? {
        let my = hostScreen.frame
        return activeClusterScreens.first {
            $0.localizedName != hostScreen.localizedName
                && abs(up ? $0.frame.minY - my.maxY : my.minY - $0.frame.maxY) <= 16
                && min($0.frame.maxX, my.maxX) - max($0.frame.minX, my.minX) >= 160
        }
    }

    /// 两块屏重叠区域的左右两端（本屏坐标）。梯子只贴边放，不挡屏幕中间的内容
    func ladderSlots(with peer: NSScreen) -> (left: CGFloat, right: CGFloat) {
        let my = hostScreen.frame
        return (max(peer.frame.minX, my.minX) - my.minX + 34, min(peer.frame.maxX, my.maxX) - my.minX - 34)
    }

    /// 同一时间只玩一样：梯子 / 滑梯、雪仗、缆车互相让路
    var canUseLadder: Bool {
        fight == nil && gondola == nil && soloLift == nil && soloFight == nil && Cfg.dockBuddyEnabled && !hasFullscreenApp && !isPaused && snowfallEnabled && view?.isPaused == false
    }

    func readyToClimb(_ b: SnowBuddy) -> Bool {
        b.climb == nil && b.boardSeat == nil && b.solo == nil && b.team == 0 && b.errand == nil && b !== draggedBuddy && !b.falling && b.ladderProgress < 0 && b.wallSide == 0
            && b.windowPile == nil && !(b.prefersDock && dockPile != nil) && t >= b.cannonActiveUntil
    }

    // MARK: 出发方

    /// 手动叫梯子：此刻没人站在地面上时，会在几秒内持续重试
    func callLadder(up: Bool, slide: Bool = false) {
        manualLadder = (up, slide && !up, t + 20)
    }

    @discardableResult
    private func askForLadder(up: Bool, count: Int, slide: Bool) -> Bool {
        guard crossLadder == nil, ladderAsk == nil, canUseLadder, let peer = ladderPeer(up: up) else { return false }
        let slots = ladderSlots(with: peer)
        guard let lead = buddies.filter({ readyToClimb($0) }).min(by: {
            min(abs($0.x - slots.left), abs($0.x - slots.right)) < min(abs($1.x - slots.left), abs($1.x - slots.right))
        }) else { return false }
        let x = abs(lead.x - slots.left) <= abs(lead.x - slots.right) ? slots.left : slots.right
        ladderAsk = CrossLadderAsk(x: x, up: up, slide: slide, peer: peer.localizedName, count: count, deadline: t + 1.5)
        SnowIPC.postPortal([
            "type": "ladderAsk", "targetScreen": peer.localizedName, "from": hostScreen.localizedName,
            "x": Double(x + hostScreen.frame.minX - peer.frame.minX), "up": up, "slide": slide
        ])
        return true
    }

    private func startLadder(_ ask: CrossLadderAsk) {
        if ask.slide {
            placeSlide(x: ask.x, isLower: false, peer: ask.peer, isSource: true)
        } else {
            placeLadder(x: ask.x, isLower: ask.up, peer: ask.peer, isSource: true)
        }
        // Dock 把地面分成左右两段，只叫梯子同侧的，免得穿过 Dock
        let climbers = buddies.filter { readyToClimb($0) && (dockRect == nil || ($0.x < size.width / 2) == (ask.x < size.width / 2)) }
            .sorted { abs($0.x - ask.x) < abs($1.x - ask.x) }
            .prefix(ask.count)
        for b in climbers {
            b.climb = CrossClimb(phase: .walk, x: ask.x, up: ask.up, arriving: false, peer: ask.peer)
            b.action = .stroll
        }
    }

    // MARK: 梯子的收放

    private func placeLadder(x: CGFloat, isLower: Bool, peer: String, isSource: Bool) {
        crossLadder?.node.removeFromParent()
        let root = SKNode()
        root.position = CGPoint(x: x, y: 0)
        root.zPosition = 8.4
        let topY = isLower ? size.height : Self.ladderHeadH
        // 从交界处往下排：下屏自上而下垂放，上屏的梯头从底边升起，两截的横档在交界处连续
        let tiles = Int(ceil(topY / LadderArt.tileH))
        for i in 0..<tiles {
            let s = SKSpriteNode(texture: LadderArt.tile, size: CGSize(width: LadderArt.tileW, height: LadderArt.tileH))
            s.anchorPoint = CGPoint(x: 0.5, y: 0)
            s.position.y = isLower ? topY - CGFloat(i + 1) * LadderArt.tileH : CGFloat(i) * LadderArt.tileH
            s.alpha = 0
            s.run(.sequence([.wait(forDuration: Double(i) * 0.035), .fadeIn(withDuration: 0.10)]))
            root.addChild(s)
        }
        if !isLower {
            for side in [-1.0, 1.0] as [CGFloat] {
                let bow = SKSpriteNode(texture: LadderArt.bow, size: CGSize(width: 20, height: 12.3))
                bow.position = CGPoint(x: side * LadderArt.halfW, y: CGFloat(tiles) * LadderArt.tileH - 1)
                bow.zPosition = 0.2
                bow.alpha = 0
                bow.run(.sequence([.wait(forDuration: 0.12), .fadeIn(withDuration: 0.12)]))
                root.addChild(bow)
            }
        }
        world.addChild(root)
        crossLadder = CrossLadder(node: root, x: x, peer: peer, isSource: isSource)
    }

    private func putAwayLadder() {
        guard let l = crossLadder else { return }
        crossLadder = nil
        crossLadderCooldown = rnd(50, 95)
        l.node.run(.sequence([.fadeOut(withDuration: 0.35), .removeFromParent()]))
        if l.isSource { SnowIPC.postPortal(["type": "ladderEnd", "targetScreen": l.peer]) }
    }

    /// 本屏进入全屏等情况：立即收梯。已经交接到对面的只删本屏残影，其余留在本屏
    func cancelLadder() {
        manualLadder = nil
        ladderAsk = nil
        for b in buddies where b.climb != nil {
            if b.climb?.handed == true { removeBuddyForPortal(b); continue }
            leaveLadder(b)
            if b.y > (ground?.topY ?? 0) + 20 { b.prefersDock = false; b.falling = true }     // 在半空：掉下去，别瞬移
        }
        putAwayLadder()
    }

    func cancelCrossPlay() {
        cancelLadder()
        cancelFight()
        cancelGondola()
        cancelSolo()
    }

    func landFromCrossing(_ b: SnowBuddy, onDock: Bool = false) {
        leaveLadder(b)
        b.y = (onDock ? dockPile : ground)?.topY ?? 0
        b.prefersDock = onDock; b.windowPile = nil
        b.groundSide = b.x < size.width / 2 ? -1 : 1
        b.dir = -b.groundSide
        b.action = .stroll; b.timer = rnd(2.5, 4.5)
        b.jellyWobbleT = 0.45
        spawnBurstParticles(at: CGPoint(x: b.x, y: b.y + 26), hearts: true)
    }

    func leaveLadder(_ b: SnowBuddy) {
        b.climb = nil
        b.body.position = .zero
        b.body.zRotation = 0
        b.pawF.zRotation = 0
    }

    // MARK: 每帧

    func stepCrossLadder(_ dt: CGFloat) {
        if let ask = ladderAsk, t > ask.deadline { ladderAsk = nil }   // 对面没应答（全屏 / 暂停 / 未运行）

        if let l = crossLadder {
            l.age += dt
            let busy = buddies.contains { $0.climb != nil }
            if !busy && l.age > 1 && (l.ended || l.age > 90) { putAwayLadder() }
            return
        }
        if let m = manualLadder {
            if t > m.until { manualLadder = nil } else { askForLadder(up: m.up, count: 3, slide: m.slide) }
            return
        }
        crossLadderCooldown -= dt
        guard crossLadderCooldown <= 0 else { return }
        crossLadderCooldown = rnd(16, 28)
        // 本屏人多时更愿意出门，人少时多半留守，两边不会长期一头挤一头空
        let home = max(1, Cfg.buddyCounts.reduce(0, +))
        let chance = buddies.count > home ? 0.9 : (buddies.count == home ? 0.5 : 0.12)
        guard buddies.count > 1, Double.random(in: 0...1) < chance else { return }
        let ups = [true, false].filter { ladderPeer(up: $0) != nil }
        guard let up = ups.randomElement() else { return }
        if up, Double.random(in: 0...1) < 0.4, askForGondola() { return }
        askForLadder(up: up, count: Int.random(in: 1...2), slide: !up && Double.random(in: 0...1) < 0.65)
    }

    /// 正在走向梯子或爬梯的小伙伴。返回 true 表示这一帧已处理
    func stepClimber(_ b: SnowBuddy, _ dt: CGFloat) -> Bool {
        guard var c = b.climb else { return false }
        guard crossLadder != nil else { leaveLadder(b); return false }

        // 半路被雪球砸中：松手掉下去，自己开伞落地
        if b.falling {
            if c.phase == .climb, !c.handed, b.y > 80, b.y < size.height - 60 {
                leaveLadder(b)
                b.prefersDock = false
                b.vx = (b.x < size.width / 2 ? 1 : -1) * rnd(60, 110)
                return false
            }
            b.falling = false
            b.vx = 0; b.vy = 0
        }

        if c.phase == .walk {
            let dx = c.x - b.x
            let step = 125 * dt
            b.y = ground?.topY ?? 0
            if abs(dx) > step {
                b.dir = dx > 0 ? 1 : -1
                b.x += b.dir * step
                b.body.position.y = abs(sin(t * 15)) * 3.4
                b.body.zRotation = sin(t * 15) * 0.05
            } else {
                b.x = c.x
                b.body.position.y = abs(sin(t * 6)) * 1.5
                b.body.zRotation = 0
                // 梯子放好、前一位让开了再上
                let clear = !buddies.contains {
                    guard $0 !== b, let o = $0.climb, o.phase == .climb else { return false }
                    return abs($0.y - b.y) < 78
                }
                if clear && (crossLadder?.age ?? 0) > 0.8 { c.phase = .climb }
            }
            b.climb = c
            b.root.xScale = b.dir
            b.root.position = CGPoint(x: b.x, y: b.y)
            return true
        }

        if let l = crossLadder, l.isSlide {
            stepSlider(b, c, l, dt)
            return true
        }

        b.y += (c.up ? 1 : -1) * Self.climbSpeed * dt
        b.x = c.x
        let beat = b.y / 14 * .pi        // 一步一档
        b.body.position = CGPoint(x: sin(beat) * 1.8, y: 0)
        b.body.zRotation = sin(beat) * 0.10
        b.pawF.zRotation = 0.35 + sin(beat) * 0.50
        b.root.xScale = b.dir
        b.root.position = CGPoint(x: b.x, y: b.y)

        if c.arriving {
            if c.up, b.y >= Self.ladderHeadH - 34 {
                // 爬出梯头，往屏幕中间一跳
                leaveLadder(b)
                b.prefersDock = false; b.windowPile = nil
                b.dir = b.x < size.width / 2 ? 1 : -1
                b.vx = b.dir * rnd(110, 170); b.vy = rnd(170, 230)
                b.falling = true
                spawnBurstParticles(at: CGPoint(x: b.x, y: b.y + 26), hearts: true)
            } else if !c.up, b.y <= (ground?.topY ?? 0) {
                landFromCrossing(b)
            }
            return true
        }

        // 出发方：头（上爬）或脚（下爬）碰到交界处就交接，身体完全过去后再删本屏这份
        if !c.handed && (c.up ? b.y >= size.height - Self.buddyH : b.y <= 0) {
            c.handed = true
            b.climb = c
            SnowIPC.postPortal([
                "type": "climb", "targetScreen": c.peer, "kind": b.kind.rawValue, "dir": Double(b.dir), "up": c.up
            ])
        }
        if c.up ? b.y >= size.height + 4 : b.y <= -Self.buddyH - 4 { removeBuddyForPortal(b) }
        return true
    }

    // MARK: 接收方

    func handleLadderMessage(_ type: String, _ msg: [String: Any]) {
        let up = (msg["up"] as? Bool) ?? true
        switch type {
        case "ladderCall":
            callLadder(up: up, slide: (msg["slide"] as? Bool) ?? false)

        case "ladderAsk":
            guard crossLadder == nil, ladderAsk == nil, canUseLadder,
                  let from = msg["from"] as? String, let x = msg["x"] as? Double,
                  x > 10, x < Double(size.width) - 10 else { return }
            if (msg["slide"] as? Bool) == true {
                placeSlide(x: CGFloat(x), isLower: true, peer: from, isSource: false)
            } else {
                placeLadder(x: CGFloat(x), isLower: !up, peer: from, isSource: false)
            }
            SnowIPC.postPortal(["type": "ladderOK", "targetScreen": from, "from": hostScreen.localizedName])

        case "ladderOK":
            guard let ask = ladderAsk, ask.peer == msg["from"] as? String else { return }
            ladderAsk = nil
            manualLadder = nil
            startLadder(ask)

        case "ladderEnd":
            if let l = crossLadder, !l.isSource { l.ended = true }

        case "climb":
            guard let raw = msg["kind"] as? Int, let kind = BuddyKind(rawValue: raw) else { return }
            let b = spawnSingleBuddy(kind: kind, nth: 0, animatePop: false)
            b.prefersDock = false
            b.dir = CGFloat((msg["dir"] as? Double) ?? 1)
            if let l = crossLadder, !hasFullscreenApp {
                b.x = l.x
                b.y = up ? -Self.buddyH : size.height
                b.climb = CrossClimb(phase: .climb, x: l.x, up: up, arriving: true, peer: l.peer,
                                     v: CGFloat((msg["v"] as? Double) ?? 0))
            } else {
                b.root.isHidden = hasFullscreenApp   // 爬到一半对面进了全屏：人先收下，退出全屏后再露面
            }
            b.root.xScale = b.dir
            b.root.position = CGPoint(x: b.x, y: b.y)

        default:
            handleFightMessage(type, msg)
        }
    }
}
