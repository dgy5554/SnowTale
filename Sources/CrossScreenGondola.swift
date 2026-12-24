import Cocoa
import SpriteKit

// MARK: - 跨屏缆车：从下屏一角斜跨两块屏，开到上屏另一头，小伙伴到站后跳伞下车（只往上开）
//
// gondolaAsk → gondolaOK 后两边各画自己那段缆索。人上齐后下屏发 gondolaGo，带上乘客名单和发车时刻；
// CACurrentMediaTime 是全机统一的时钟，两个进程各自按它算车厢位置，过交界处无需逐帧同步。
// 发车后乘客归上屏所有，下屏的车厢只是画面。

@MainActor final class Gondola {
    let root = SKNode()
    let car = SKNode()
    let a: CGPoint, b: CGPoint      // 起点 / 终点（本屏坐标）
    let peer: String
    let isLower: Bool
    var age: CGFloat = 0
    var kinds: [SnowScene.BuddyKind] = []
    var riders: [SKNode] = []
    var departAt: Double?
    var dropped = 0
    var solo = false                // 单屏缆车：两头都在本屏
    var start: SoloSpot?, end: SoloSpot?
    var duration: Double { Double(hypot(b.x - a.x, b.y - a.y)) / 150 }

    init(a: CGPoint, b: CGPoint, peer: String, isLower: Bool) {
        self.a = a; self.b = b; self.peer = peer; self.isLower = isLower
    }

    static let seats: [CGFloat] = [0, -28, 28]
    static let floorY: CGFloat = -74

    func seat(_ kind: SnowScene.BuddyKind, node: SKNode) {
        node.setScale(0.8)
        node.position = CGPoint(x: Self.seats[kinds.count % 3], y: Self.floorY)
        node.zPosition = 0.4
        car.addChild(node)
        kinds.append(kind)
        riders.append(node)
    }
}

@MainActor private enum GondolaArt {
    static let red = CGColor(red: 0.84, green: 0.17, blue: 0.23, alpha: 1)
    static let gold = CGColor(red: 0.98, green: 0.84, blue: 0.32, alpha: 1)
    static let size = CGSize(width: 108, height: 84)

    static let back = LadderArt.texture(size) { ctx in
        ctx.setStrokeColor(CGColor(red: 0.30, green: 0.34, blue: 0.42, alpha: 1))
        ctx.setLineWidth(3.4)
        ctx.move(to: CGPoint(x: 54, y: 82)); ctx.addLine(to: CGPoint(x: 54, y: 60)); ctx.strokePath()
        ctx.setFillColor(CGColor(red: 0.30, green: 0.34, blue: 0.42, alpha: 1))
        ctx.fill(CGRect(x: 45, y: 78, width: 18, height: 5))
        ctx.setFillColor(CGColor(red: 0.74, green: 0.89, blue: 0.98, alpha: 0.55))
        ctx.fill(CGRect(x: 7, y: 6, width: 94, height: 50))
        ctx.setFillColor(red)
        for x in [5, 98] as [CGFloat] { ctx.fill(CGRect(x: x, y: 6, width: 5, height: 50)) }
        ctx.addPath(CGPath(roundedRect: CGRect(x: 1, y: 54, width: 106, height: 9), cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))     // 车顶积雪
        ctx.addPath(CGPath(roundedRect: CGRect(x: 3, y: 60, width: 102, height: 6), cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.fillPath()
    }

    static let front = LadderArt.texture(size) { ctx in
        ctx.setFillColor(red)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 3, y: 3, width: 102, height: 23), cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
        ctx.fill(CGRect(x: 3, y: 21, width: 102, height: 3))
        ctx.setStrokeColor(gold); ctx.setLineWidth(2); ctx.setLineCap(.round)
        for i in 0..<3 {
            let r = CGFloat(i) * .pi / 3 + .pi / 6
            ctx.move(to: CGPoint(x: 54 - cos(r) * 7, y: 12 - sin(r) * 7)); ctx.addLine(to: CGPoint(x: 54 + cos(r) * 7, y: 12 + sin(r) * 7))
        }
        ctx.strokePath()
    }

    /// 糖果条纹立柱，柱顶一个滑轮
    static func mast(_ height: CGFloat) -> SKSpriteNode {
        let s = CGSize(width: 30, height: height + 15)
        let n = SKSpriteNode(texture: LadderArt.texture(s) { ctx in
            for (w, c, dash) in [(11, CGColor(red: 0.45, green: 0.10, blue: 0.16, alpha: 0.7), []), (9, CGColor(red: 1, green: 1, blue: 1, alpha: 1), []),
                                 (9, red, [8, 10])] as [(CGFloat, CGColor, [CGFloat])] {
                ctx.setLineWidth(w); ctx.setStrokeColor(c); ctx.setLineDash(phase: 0, lengths: dash)
                ctx.move(to: CGPoint(x: 15, y: 0)); ctx.addLine(to: CGPoint(x: 15, y: height)); ctx.strokePath()
            }
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setFillColor(CGColor(red: 0.30, green: 0.34, blue: 0.42, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 2, y: height - 13, width: 26, height: 26))
            ctx.setFillColor(gold)
            ctx.fillEllipse(in: CGRect(x: 9, y: height - 6, width: 12, height: 12))
        }, size: s)
        n.anchorPoint = CGPoint(x: 0.5, y: 0)
        return n
    }
}

extension SnowScene {
    private static let cableY: CGFloat = 80

    func callGondola() { manualGondola = t + 20 }

    /// 由下屏发起。算不出合适路线（两屏错位太多）或暂时没人能坐时返回 false
    @discardableResult
    func askForGondola() -> Bool {
        guard canUseLadder, crossLadder == nil, ladderAsk == nil, t > gondolaAskUntil, let peer = ladderPeer(up: true),
              let lead = buddies.filter({ readyToClimb($0) }).randomElement() else { return false }
        let my = hostScreen.frame, pf = peer.frame, seam = ladderSlots(with: peer)
        let inward: CGFloat = lead.x < size.width / 2 ? 1 : -1
        let a = CGPoint(x: my.minX + (inward > 0 ? 64 : size.width - 64), y: my.minY + Self.cableY)
        let by = pf.minY + pf.height * 0.34
        let k = (my.maxY - a.y) / (by - a.y)        // 交界处在全程中的比例
        var bx = inward > 0 ? pf.maxX - 110 : pf.minX + 110
        let crossX = max(my.minX + seam.left + 40, min(my.minX + seam.right - 40, a.x + (bx - a.x) * k))
        bx = a.x + (crossX - a.x) / k
        guard bx > pf.minX + 70, bx < pf.maxX - 70 else { return false }
        gondolaAskUntil = t + 1.5
        gondolaRoute = (a, CGPoint(x: bx, y: by))
        SnowIPC.postPortal([
            "type": "gondolaAsk", "targetScreen": peer.localizedName, "from": hostScreen.localizedName,
            "ax": Double(a.x), "ay": Double(a.y), "bx": Double(bx), "by": Double(by)
        ])
        return true
    }

    private func placeGondola(a ga: CGPoint, b gb: CGPoint, peer: String, isLower: Bool, masts: [(top: CGPoint, base: CGFloat)]? = nil) {
        let o = hostScreen.frame.origin
        let g = Gondola(a: CGPoint(x: ga.x - o.x, y: ga.y - o.y), b: CGPoint(x: gb.x - o.x, y: gb.y - o.y), peer: peer, isLower: isLower)
        g.root.zPosition = 8.3
        // 深色描边 + 浅色绳芯，深浅壁纸上都看得清
        for (h, color) in [(4.5, NSColor(calibratedRed: 0.20, green: 0.23, blue: 0.32, alpha: 0.9)),
                           (2, NSColor(calibratedRed: 0.93, green: 0.95, blue: 1.0, alpha: 1))] as [(CGFloat, NSColor)] {
            let cable = SKSpriteNode(color: color, size: CGSize(width: hypot(g.b.x - g.a.x, g.b.y - g.a.y), height: h))
            cable.anchorPoint = CGPoint(x: 0, y: 0.5)
            cable.position = g.a
            cable.zRotation = atan2(g.b.y - g.a.y, g.b.x - g.a.x)
            cable.zPosition = h > 3 ? 0 : 0.02
            g.root.addChild(cable)
        }
        for (foot, base) in masts ?? [(isLower ? g.a : g.b, 0)] {
            let mast = GondolaArt.mast(foot.y - base)
            mast.position = CGPoint(x: foot.x, y: base)
            mast.zPosition = -0.1
            g.root.addChild(mast)
        }
        for (tex, z) in [(GondolaArt.back, 0.2), (GondolaArt.front, 0.8)] as [(SKTexture, CGFloat)] {
            let s = SKSpriteNode(texture: tex, size: GondolaArt.size)
            s.anchorPoint = CGPoint(x: 0.5, y: 82 / 84)
            s.zPosition = z
            g.car.addChild(s)
        }
        g.car.position = g.a
        g.car.zPosition = 0.1
        g.root.addChild(g.car)
        g.root.alpha = 0
        g.root.run(.fadeIn(withDuration: 0.4))
        world.addChild(g.root)
        gondola = g
    }

    func placeSoloGondola(a: CGPoint, b: CGPoint, start: SoloSpot?, end: SoloSpot?) {
        let o = hostScreen.frame.origin
        placeGondola(a: CGPoint(x: a.x + o.x, y: a.y + o.y), b: CGPoint(x: b.x + o.x, y: b.y + o.y), peer: "", isLower: true,
                     masts: [(a, start?.topY ?? 0), (b, end?.topY ?? 0)])
        gondola?.solo = true
        gondola?.start = start
        gondola?.end = end
    }

    /// 单屏：起点或终点的窗口没了，乘客从车厢里掉出来
    private func spillGondola(_ g: Gondola) {
        for i in g.dropped..<max(g.dropped, g.kinds.count) {
            let b = spawnSingleBuddy(kind: g.kinds[i], nth: 0, animatePop: false)
            b.prefersDock = false
            b.x = max(20, min(size.width - 20, g.car.position.x + Gondola.seats[i % 3]))
            b.y = max(0, g.car.position.y + Gondola.floorY)
            b.vx = rnd(-80, 80); b.vy = rnd(60, 120)
            b.falling = true
            b.root.position = CGPoint(x: b.x, y: b.y)
        }
        removeGondola()
    }

    private func removeGondola() {
        guard let g = gondola else { return }
        gondola = nil
        crossLadderCooldown = max(crossLadderCooldown, rnd(45, 80))
        soloCooldown = rnd(60, 110)
        for b in buddies where b.boardSeat != nil {
            b.boardSeat = nil
            if g.solo { standHere(b) }
        }
        g.root.run(.sequence([.fadeOut(withDuration: 0.4), .removeFromParent()]))
    }

    /// 提前收场。没发车：乘客退回下屏地面；已发车：还没下车的由上屏接收
    func cancelGondola() {
        manualGondola = nil
        guard let g = gondola else { return }
        if g.solo {
            settle(Array(g.kinds.dropFirst(g.dropped)), nearX: g.a.x)
        } else if g.isLower, g.departAt == nil {
            SnowIPC.postPortal(["type": "gondolaEnd", "targetScreen": g.peer])
            settle(g.kinds, nearX: g.a.x)
        } else if !g.isLower, g.departAt != nil {
            settle(Array(g.kinds.dropFirst(g.dropped)), nearX: size.width / 2)
        }
        removeGondola()
    }

    private func settle(_ kinds: [BuddyKind], nearX x: CGFloat) {
        guard Cfg.dockBuddyEnabled else { return }
        for (i, kind) in kinds.enumerated() {
            let b = spawnSingleBuddy(kind: kind, nth: 0, animatePop: false)
            b.prefersDock = false
            b.x = x + CGFloat(i) * 26
            b.y = ground?.topY ?? 0
            b.groundSide = b.x < size.width / 2 ? -1 : 1
            b.root.position = CGPoint(x: b.x, y: b.y)
            b.root.isHidden = hasFullscreenApp
        }
    }

    // MARK: 每帧

    func stepGondola(_ dt: CGFloat) {
        guard let g = gondola else {
            if let until = manualGondola {
                if t > until { manualGondola = nil } else { askForGondola() }
            }
            return
        }
        guard Cfg.dockBuddyEnabled else { cancelGondola(); return }
        if g.solo, ![(g.start, g.a.x), (g.end, g.b.x)].allSatisfy({ s in s.0.map { spotHolds($0, at: [s.1]) } ?? true }) {
            spillGondola(g)
            return
        }
        g.age += dt
        let now = CACurrentMediaTime()
        g.car.zRotation = CGFloat(sin(now * 1.7)) * (g.departAt == nil ? 0.012 : 0.045)

        guard let depart = g.departAt else {
            if g.isLower {
                let waiting = buddies.contains { $0.boardSeat != nil }
                if waiting && g.age < 13 { return }
                for b in buddies { b.boardSeat = nil }
                if g.kinds.isEmpty { cancelGondola(); return }
                g.departAt = now + 0.7
                if !g.solo { SnowIPC.postPortal(["type": "gondolaGo", "targetScreen": g.peer, "kinds": g.kinds.map { $0.rawValue }, "at": now + 0.7]) }
            } else if g.age > 20 {
                removeGondola()     // 下屏没有动静了
            }
            return
        }

        let k = CGFloat(max(0, min(1, (now - depart) / g.duration)))
        let e = k * k * (3 - 2 * k)
        g.car.position = CGPoint(x: g.a.x + (g.b.x - g.a.x) * e, y: g.a.y + (g.b.y - g.a.y) * e)
        guard k >= 1 else { return }
        let since = now - depart - g.duration
        // 到站：一个接一个跳下去，朝屏幕中间飘
        if !g.isLower || g.solo, g.dropped < g.kinds.count, since > 0.3 + Double(g.dropped) * 0.55 {
            let i = g.dropped
            g.dropped += 1
            let seat = g.riders[i]
            let p = CGPoint(x: g.b.x + seat.position.x, y: g.b.y + Gondola.floorY + 6)
            seat.removeFromParent()
            let b = spawnSingleBuddy(kind: g.kinds[i], nth: 0, animatePop: false)
            b.prefersDock = false; b.windowPile = nil
            b.x = p.x; b.y = p.y
            b.dir = p.x < size.width / 2 ? 1 : -1
            b.vx = b.dir * rnd(120, 260); b.vy = rnd(130, 190)
            if g.end != nil { b.vx = CGFloat(i - 1) * 50; b.vy = 110 }     // 直接下到窗口顶上
            b.falling = true
            b.root.xScale = b.dir
            b.root.position = p
            spawnBurstParticles(at: CGPoint(x: p.x, y: p.y + 24), hearts: true)
        }
        if since > 0.3 + Double(g.kinds.count) * 0.55 + 1 { removeGondola() }
    }

    /// 正走向缆车的小伙伴。返回 true 表示这一帧已处理
    func stepBoarder(_ b: SnowBuddy, _ dt: CGFloat) -> Bool {
        guard let seat = b.boardSeat else { return false }
        guard let g = gondola, g.isLower, g.departAt == nil,
              g.solo ? b.windowPile === g.start?.pile : b.windowPile == nil && !(b.prefersDock && dockPile != nil) else {
            b.boardSeat = nil
            return false
        }
        if b.falling { return false }       // 被砸得跳起来：落地后接着走
        if g.solo {
            guard walkBuddy(b, to: g.a.x + Gondola.seats[seat], y: g.start?.topY, speed: 140, dt: dt) else { return true }
        }
        let dx = g.a.x + Gondola.seats[seat] - b.x
        let step = 140 * dt
        if !g.solo { b.y = ground?.topY ?? 0 }
        if abs(dx) > step {
            b.dir = dx > 0 ? 1 : -1
            b.x += b.dir * step
            b.body.position.y = abs(sin(t * 15)) * 3.4
            b.body.zRotation = sin(t * 15) * 0.05
            b.root.xScale = b.dir
            b.root.position = CGPoint(x: b.x, y: b.y)
            return true
        }
        b.boardSeat = nil
        spawnBurstParticles(at: CGPoint(x: b.x, y: b.y + 30), hearts: true)
        g.seat(b.kind, node: makeBuddyNode(kind: b.kind).0)
        removeBuddyForPortal(b)
        return true
    }

    // MARK: 消息

    func handleGondolaMessage(_ type: String, _ msg: [String: Any]) {
        switch type {
        case "gondolaCall":
            callGondola()

        case "gondolaAsk":
            guard canUseLadder, crossLadder == nil, ladderAsk == nil, let from = msg["from"] as? String,
                  let ax = msg["ax"] as? Double, let ay = msg["ay"] as? Double,
                  let bx = msg["bx"] as? Double, let by = msg["by"] as? Double else { return }
            placeGondola(a: CGPoint(x: ax, y: ay), b: CGPoint(x: bx, y: by), peer: from, isLower: false)
            SnowIPC.postPortal(["type": "gondolaOK", "targetScreen": from, "from": hostScreen.localizedName])

        case "gondolaOK":
            guard let from = msg["from"] as? String else { return }
            guard let r = gondolaRoute, canUseLadder, crossLadder == nil else {
                SnowIPC.postPortal(["type": "gondolaEnd", "targetScreen": from])
                return
            }
            gondolaRoute = nil
            manualGondola = nil
            placeGondola(a: r.a, b: r.b, peer: from, isLower: true)
            guard let g = gondola else { return }
            let guests = buddies.filter { readyToClimb($0) && (dockRect == nil || ($0.x < size.width / 2) == (g.a.x < size.width / 2)) }
                .sorted { abs($0.x - g.a.x) < abs($1.x - g.a.x) }
                .prefix(3)
            for (i, b) in guests.enumerated() { b.boardSeat = i; b.action = .stroll }

        case "gondolaGo":
            let kinds = ((msg["kinds"] as? [Int]) ?? []).compactMap { BuddyKind(rawValue: $0) }
            guard let g = gondola, !g.isLower, !hasFullscreenApp else { settle(kinds, nearX: size.width / 2); return }
            for kind in kinds { g.seat(kind, node: makeBuddyNode(kind: kind).0) }
            g.departAt = (msg["at"] as? Double) ?? CACurrentMediaTime()

        case "gondolaEnd":
            if let g = gondola, !g.isLower, g.departAt == nil { removeGondola() }

        default:
            break
        }
    }
}
