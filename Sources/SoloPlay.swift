import Cocoa
import SpriteKit

// MARK: - 单屏玩法：没有上下相邻的屏幕时，把打开的窗口顶边当平台来爬梯、滑梯、坐缆车；另有左右分队打雪仗
//
// 平台是某个窗口露在外面的顶边；没有合适的窗口时，用屏幕顶部的一朵云代替。
// 窗口被拖走、关掉或挡住时平台失效，正在玩的小伙伴掉下来，自己开伞。

enum SoloPlay { case ladder, slide, gondola, fight }

struct SoloSpot {
    weak var pile: Pile?
    let isCloud: Bool
    let left: CGFloat, right: CGFloat, topY: CGFloat
    let pileMinX: CGFloat
    var midX: CGFloat { (left + right) / 2 }
}

struct SoloRide {
    enum Phase { case walk, climb, cross, slide }
    var phase: Phase
}

@MainActor final class SoloLift {
    let root = SKNode()
    let spot: SoloSpot
    let ladderX: CGFloat
    let slide: CrossLadder?
    var age: CGFloat = 0
    init(spot: SoloSpot, ladderX: CGFloat, slide: CrossLadder?) {
        self.spot = spot; self.ladderX = ladderX; self.slide = slide
    }
}

@MainActor final class SnowWall {
    static let height: CGFloat = 50
    let node: SKSpriteNode
    let x: CGFloat
    let team: Int
    var hp = 8
    var top: CGFloat { Self.height * CGFloat(hp) / 8 }
    init(x: CGFloat, team: Int) {
        self.x = x; self.team = team
        node = SKSpriteNode(texture: team < 0 ? SoloArt.redWall : SoloArt.blueWall, size: CGSize(width: 50, height: 84))
        node.anchorPoint = CGPoint(x: 0.5, y: 0)
        node.position = CGPoint(x: x, y: -2)
        node.zPosition = 8.6
    }
}

struct SoloFight {
    let until: CGFloat
    var nextThrow: CGFloat
    let walls: [SnowWall]
    var left = 0, right = 0
}

@MainActor private enum SoloArt {
    static let redWall = wall(CGColor(red: 0.88, green: 0.18, blue: 0.24, alpha: 1))
    static let blueWall = wall(CGColor(red: 0.20, green: 0.48, blue: 0.90, alpha: 1))

    private static func wall(_ flag: CGColor) -> SKTexture {
        LadderArt.texture(CGSize(width: 50, height: 84)) { ctx in
            ctx.setStrokeColor(CGColor(red: 0.45, green: 0.28, blue: 0.14, alpha: 1))
            ctx.setLineWidth(2.4)
            ctx.move(to: CGPoint(x: 25, y: 44)); ctx.addLine(to: CGPoint(x: 25, y: 83)); ctx.strokePath()
            ctx.setFillColor(flag)
            ctx.move(to: CGPoint(x: 26, y: 82)); ctx.addLine(to: CGPoint(x: 47, y: 74)); ctx.addLine(to: CGPoint(x: 26, y: 66))
            ctx.closePath(); ctx.fillPath()
            for row in 0..<4 {
                let y = CGFloat(row) * 12.5
                for col in -1..<3 {
                    let x = CGFloat(col) * 21 + (row % 2 == 0 ? 3 : 13.5)
                    let r = CGRect(x: max(2, x), y: y, width: min(48, x + 20) - max(2, x), height: 11.5)
                    guard r.width > 4 else { continue }
                    ctx.setFillColor(CGColor(red: 0.62, green: 0.76, blue: 0.92, alpha: 1))
                    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 2, cornerHeight: 2, transform: nil)); ctx.fillPath()
                    ctx.setFillColor(CGColor(red: 0.96, green: 0.98, blue: 1, alpha: 1))
                    ctx.addPath(CGPath(roundedRect: CGRect(x: r.minX, y: r.minY + 2, width: r.width, height: r.height - 2), cornerWidth: 2, cornerHeight: 2, transform: nil))
                    ctx.fillPath()
                }
            }
        }
    }

    static let cloud = LadderArt.texture(CGSize(width: 280, height: 74)) { ctx in
        for (dy, c) in [(0, CGColor(red: 0.66, green: 0.77, blue: 0.92, alpha: 1)), (5, CGColor(red: 0.98, green: 0.99, blue: 1, alpha: 1))] as [(CGFloat, CGColor)] {
            ctx.setFillColor(c)
            for (x, w, h) in [(4, 90, 40), (52, 96, 54), (112, 100, 56), (176, 98, 46)] as [(CGFloat, CGFloat, CGFloat)] {
                ctx.fillEllipse(in: CGRect(x: x, y: 2 + dy, width: w, height: h))
            }
        }
    }
}

extension SnowScene {
    var soloMode: Bool { ladderPeer(up: true) == nil && ladderPeer(up: false) == nil }

    func callSolo(_ play: SoloPlay) { manualSolo = (play, t + 20) }

    // MARK: 地形

    private var dockDeck: Pile? { dockPile.flatMap { $0.width > 60 ? $0 : nil } }

    func walkY(at x: CGFloat) -> CGFloat {
        if let d = dockDeck, x > d.minX, x < d.minX + d.width { return d.topY }
        return ground?.topY ?? 0
    }

    /// 每个窗口露在外面的最长一段顶边
    private func windowSpots() -> [SoloSpot] {
        order.compactMap { item in
            guard let p = piles[item.id], p.topY > 230, p.topY < size.height - 95 else { return nil }
            var best = 0..<0, start = 0
            for c in 0...p.count where c == p.count || p.occ[c] {
                if c - start > best.count { best = start..<c }
                start = c + 1
            }
            guard CGFloat(best.count) * Cfg.colW >= 190 else { return nil }
            return SoloSpot(pile: p, isCloud: false, left: p.colX(best.lowerBound), right: p.colX(best.upperBound - 1), topY: p.topY, pileMinX: p.minX)
        }
    }

    private func cloudSpot() -> SoloSpot {
        let mid = size.width * (Bool.random() ? 0.3 : 0.7)
        return SoloSpot(pile: nil, isCloud: true, left: mid - 118, right: mid + 118, topY: size.height - 125, pileMinX: 0)
    }

    func spotHolds(_ s: SoloSpot, at xs: [CGFloat]) -> Bool {
        if s.isCloud { return true }
        guard let p = s.pile, piles.values.contains(where: { $0 === p }),
              abs(p.topY - s.topY) < 0.5, abs(p.minX - s.pileMinX) < 0.5 else { return false }
        return xs.allSatisfy { x in p.col(at: x).map { !p.occ[$0] } ?? false }
    }

    private func soloReady(_ b: SnowBuddy) -> Bool {
        b.climb == nil && b.boardSeat == nil && b.solo == nil && b.errand == nil && b !== draggedBuddy && !b.falling
            && b.ladderProgress < 0 && b.wallSide == 0 && t >= b.cannonActiveUntil
    }

    /// 按现在的位置重新认定站在 Dock 还是地面，免得活动中途取消后瞬移
    func standHere(_ b: SnowBuddy) {
        guard b.windowPile == nil else { return }
        b.prefersDock = dockDeck.map { b.x > $0.minX && b.x < $0.minX + $0.width } ?? false
        b.groundSide = b.x < size.width / 2 ? -1 : 1
    }

    /// 走到 x；脚下跟着 Dock 或地面起伏。到了返回 true
    func walkBuddy(_ b: SnowBuddy, to x: CGFloat, y: CGFloat? = nil, speed: CGFloat, dt: CGFloat) -> Bool {
        let dx = x - b.x, step = speed * dt
        let arrived = abs(dx) <= step
        if arrived { b.x = x } else { b.dir = dx > 0 ? 1 : -1; b.x += b.dir * step }
        if let y { b.y = y } else { b.y += (walkY(at: b.x) - b.y) * min(1, dt * 12) }
        b.body.position = CGPoint(x: 0, y: arrived ? abs(sin(t * 6)) * 1.5 : abs(sin(t * 15)) * 3.4)
        b.body.zRotation = arrived ? 0 : sin(t * 15) * 0.05
        b.root.xScale = b.dir
        b.root.position = CGPoint(x: b.x, y: b.y)
        return arrived
    }

    // MARK: 调度

    func stepSolo(_ dt: CGFloat) {
        if let l = soloLift { stepLift(l, dt) }
        if soloFight != nil { stepSoloFight() }
        guard soloMode else { manualSolo = nil; return }
        if let m = manualSolo {
            if t > m.until || startSolo(m.play, count: 3) { manualSolo = nil }
            return
        }
        guard canUseLadder else { return }
        soloCooldown -= dt
        guard soloCooldown <= 0 else { return }
        soloCooldown = rnd(20, 35)
        // 有小伙伴待在窗口上时多安排滑梯，免得一直下不来
        let perched = buddies.contains { $0.windowPile != nil }
        let plays: [SoloPlay] = perched ? [.slide, .slide, .gondola, .fight] : [.ladder, .ladder, .slide, .gondola, .fight]
        if let play = plays.randomElement() { startSolo(play, count: Int.random(in: 1...2)) }
    }

    @discardableResult
    private func startSolo(_ play: SoloPlay, count: Int) -> Bool {
        guard canUseLadder, crossLadder == nil, ladderAsk == nil else { return false }
        switch play {
        case .ladder, .slide: return startLift(slide: play == .slide, count: count)
        case .gondola: return startSoloGondola()
        case .fight: return startSoloFight()
        }
    }

    func cancelSolo() {
        manualSolo = nil
        if let l = soloLift { dropRiders(); removeLift(l) }
        if let f = soloFight { endSoloFight(f, scored: false) }
        for b in buddies { b.errand = nil }
    }

    // MARK: 梯子和滑梯

    private func slideTrack(x: CGFloat, dir: CGFloat, topY: CGFloat) -> SlideTrack? {
        let room = dir > 0 ? size.width - x : x
        guard room >= 330 else { return nil }
        var floor: CGFloat = 0, reach = room - 60
        if let d = dockDeck {
            let lo = min(x + dir * 70, x + dir * 280), hi = max(x + dir * 70, x + dir * 280)
            if hi > d.minX - 20, lo < d.minX + d.width + 20 {      // 出口正好在 Dock 上方：滑到 Dock 顶上
                floor = d.topY
                reach = (dir > 0 ? d.minX + d.width - x : x - d.minX) - 40
                guard reach >= 200 else { return nil }
            }
        }
        guard topY - floor >= 150 else { return nil }
        return SlideTrack(x: x, height: topY, inward: dir, reach: reach, floor: floor)
    }

    private func startLift(slide wantSlide: Bool, count: Int) -> Bool {
        let windows = windowSpots()
        // 优先选上面已经站着小伙伴的窗口
        let perched = windows.filter { s in buddies.contains { $0.windowPile === s.pile && soloReady($0) } }
        for spot in (wantSlide ? perched.shuffled() : []) + windows.shuffled() + [cloudSpot()] {
            let walkers = buddies.filter { soloReady($0) && $0.windowPile == nil }
            let onTop = wantSlide && !spot.isCloud ? buddies.filter { soloReady($0) && $0.windowPile === spot.pile } : []
            guard !(walkers.isEmpty && onTop.isEmpty) else { continue }

            var slide: CrossLadder?
            var ladderX = abs((walkers.first?.x ?? 0) - spot.left) < abs((walkers.first?.x ?? 0) - spot.right) ? spot.left + 22 : spot.right - 22
            let art = SKNode()
            if wantSlide {
                // 先试朝窗口外侧滑，放不下再朝里
                let ends: [(CGFloat, CGFloat)] = [(spot.right - 42, 1), (spot.left + 42, -1)].shuffled() + [(spot.right - 42, -1), (spot.left + 42, 1)].shuffled()
                guard let (x, track) = ends.lazy.compactMap({ e in self.slideTrack(x: e.0, dir: e.1, topY: spot.topY).map { (e.0, $0) } }).first else { continue }
                art.addChild(SlideArt.trackNode(track, height: spot.topY))
                let gate = SKSpriteNode(texture: SlideArt.gate, size: CGSize(width: 76, height: 92))
                gate.anchorPoint = CGPoint(x: 0.5, y: 0)
                gate.position = CGPoint(x: x, y: spot.topY)
                art.addChild(gate)
                slide = CrossLadder(node: art, x: x, peer: "", isSource: false, isSlide: true, track: track)
                ladderX = x > spot.midX ? spot.left + 22 : spot.right - 22
            }
            let climbers = walkers.sorted { abs($0.x - ladderX) < abs($1.x - ladderX) }.prefix(max(0, count - onTop.count))
            guard !(climbers.isEmpty && onTop.isEmpty) else { continue }

            let l = SoloLift(spot: spot, ladderX: ladderX, slide: slide)
            l.root.zPosition = 8.4
            if spot.isCloud {
                let c = SKSpriteNode(texture: SoloArt.cloud, size: CGSize(width: 280, height: 74))
                c.anchorPoint = CGPoint(x: 0.5, y: 0)
                c.position = CGPoint(x: spot.midX, y: spot.topY - 50)
                c.zPosition = 0.3
                l.root.addChild(c)
            }
            if !climbers.isEmpty { l.root.addChild(soloLadder(x: ladderX, base: walkY(at: ladderX), top: spot.topY)) }
            l.root.addChild(art)
            l.root.alpha = 0
            l.root.run(.fadeIn(withDuration: 0.35))
            world.addChild(l.root)
            soloLift = l
            for b in climbers { b.solo = SoloRide(phase: .walk); b.action = .stroll }
            for b in onTop.prefix(count) { b.solo = SoloRide(phase: .cross); b.action = .stroll }
            return true
        }
        return false
    }

    private func soloLadder(x: CGFloat, base: CGFloat, top: CGFloat) -> SKNode {
        let n = SKNode()
        var y = top
        while y > base {
            let h = min(LadderArt.tileH, y - base)
            let tex = h < LadderArt.tileH
                ? SKTexture(rect: CGRect(x: 0, y: 1 - h / LadderArt.tileH, width: 1, height: h / LadderArt.tileH), in: LadderArt.tile) : LadderArt.tile
            let s = SKSpriteNode(texture: tex, size: CGSize(width: LadderArt.tileW, height: h))
            s.anchorPoint = CGPoint(x: 0.5, y: 0)
            y -= h
            s.position = CGPoint(x: x, y: y)
            n.addChild(s)
        }
        for side in [-1.0, 1.0] as [CGFloat] {
            let bow = SKSpriteNode(texture: LadderArt.bow, size: CGSize(width: 20, height: 12.3))
            bow.position = CGPoint(x: x + side * LadderArt.halfW, y: top)
            bow.zPosition = 0.4
            n.addChild(bow)
        }
        return n
    }

    private func stepLift(_ l: SoloLift, _ dt: CGFloat) {
        l.age += dt
        let riders = buddies.contains { $0.solo != nil }
        let xs = [l.ladderX] + (l.slide.map { [$0.x] } ?? [])
        if !Cfg.dockBuddyEnabled || !spotHolds(l.spot, at: xs) || l.age > 100 {
            dropRiders()
            removeLift(l)
        } else if !riders && l.age > 1 {
            removeLift(l)
        }
    }

    private func removeLift(_ l: SoloLift) {
        soloLift = nil
        soloCooldown = rnd(60, 110)
        l.root.run(.sequence([.fadeOut(withDuration: 0.35), .removeFromParent()]))
    }

    private func dropRiders() {
        for b in buddies {
            guard let r = b.solo else { continue }
            b.solo = nil
            leaveLadder(b)
            standHere(b)
            guard r.phase != .walk, !hasFullscreenApp, b.y > walkY(at: b.x) + 6 else { continue }
            b.windowPile = nil
            b.prefersDock = false
            b.vx = rnd(-60, 60); b.vy = 60
            b.falling = true
        }
    }

    func stepSoloRider(_ b: SnowBuddy, _ dt: CGFloat) -> Bool {
        guard var r = b.solo else { return false }
        guard let l = soloLift else { b.solo = nil; leaveLadder(b); return false }
        if b.falling {      // 被雪球砸中：在地上跳一下接着走，在半空就掉下去
            if r.phase != .walk { b.solo = nil; leaveLadder(b); b.windowPile = nil; b.prefersDock = false }
            return false
        }
        switch r.phase {
        case .walk:
            b.prefersDock = false
            if walkBuddy(b, to: l.ladderX, speed: 150, dt: dt), l.age > 0.8,
               !buddies.contains(where: { $0 !== b && $0.solo?.phase == .climb && abs($0.y - b.y) < 78 }) {
                r.phase = .climb
            }
        case .climb:
            b.y += 118 * dt
            b.x = l.ladderX
            let beat = b.y / 14 * .pi
            b.body.position = CGPoint(x: sin(beat) * 1.8, y: 0)
            b.body.zRotation = sin(beat) * 0.10
            b.pawF.zRotation = 0.35 + sin(beat) * 0.50
            if b.y >= l.spot.topY {
                b.y = l.spot.topY
                leaveLadder(b)
                b.windowPile = l.spot.pile
                b.dir = b.x < l.spot.midX ? 1 : -1
                spawnBurstParticles(at: CGPoint(x: b.x, y: b.y + 26), hearts: true)
                r.phase = .cross
                if l.slide == nil && !l.spot.isCloud {      // 只是上来玩：留在窗口上散步
                    b.solo = nil
                    b.action = .stroll; b.timer = rnd(2.5, 4.5)
                    b.root.position = CGPoint(x: b.x, y: b.y)
                    return true
                }
            }
            b.root.xScale = b.dir
            b.root.position = CGPoint(x: b.x, y: b.y)
        case .cross:
            let goal = l.slide?.x ?? (l.ladderX < l.spot.midX ? l.spot.right - 8 : l.spot.left + 8)
            guard walkBuddy(b, to: goal, y: l.spot.topY, speed: 95, dt: dt) else { break }
            if l.slide != nil {
                guard !buddies.contains(where: { $0 !== b && $0.solo?.phase == .slide && ($0.climb?.s ?? 999) < 130 && $0.climb?.phase == .climb }) else { break }
                b.windowPile = nil
                b.climb = CrossClimb(phase: .climb, x: goal, up: false, arriving: true, peer: "", v: 150)
                r.phase = .slide
            } else {        // 云上没有别的路：跳伞
                b.solo = nil
                b.dir = goal > l.spot.midX ? 1 : -1
                b.vx = b.dir * rnd(110, 220); b.vy = rnd(150, 200)
                b.falling = true
                return false
            }
        case .slide:
            guard let c = b.climb, let s = l.slide else { b.solo = nil; return false }
            stepSlider(b, c, s, dt)
            if b.climb == nil { b.solo = nil; return true }
        }
        b.solo = r
        return true
    }

    // MARK: 缆车

    private func startSoloGondola() -> Bool {
        let spots = windowSpots()
        let ready = buddies.filter { soloReady($0) }
        var routes: [(a: CGPoint, b: CGPoint, start: SoloSpot?, end: SoloSpot?, riders: [SnowBuddy])] = []
        for s in spots {
            let riders = ready.filter { $0.windowPile === s.pile }
            guard !riders.isEmpty else { continue }
            for e in spots where e.pile !== s.pile && abs(e.midX - s.midX) >= 260 {
                routes.append((CGPoint(x: s.midX, y: s.topY + 80), CGPoint(x: e.midX, y: e.topY + 80), s, e, riders))
            }
        }
        let walkers = ready.filter { $0.windowPile == nil }
        if routes.isEmpty, !walkers.isEmpty {
            for e in spots {
                let a = CGPoint(x: e.midX > size.width / 2 ? 64 : size.width - 64, y: 80)
                let b = CGPoint(x: e.midX, y: e.topY + 80)
                if abs(b.x - a.x) > 220 { routes.append((a, b, nil, e, walkers)) }
            }
            if routes.isEmpty {
                let l = Bool.random()
                routes.append((CGPoint(x: l ? 64 : size.width - 64, y: 80), CGPoint(x: l ? size.width - 110 : 110, y: min(size.height * 0.5, 480)), nil, nil, walkers))
            }
        }
        guard let r = routes.randomElement() else { return false }
        placeSoloGondola(a: r.a, b: r.b, start: r.start, end: r.end)
        for (i, b) in r.riders.sorted(by: { abs($0.x - r.a.x) < abs($1.x - r.a.x) }).prefix(3).enumerated() {
            b.boardSeat = i
            b.action = .stroll
        }
        return true
    }

    // MARK: 左右分队打雪仗

    private func startSoloFight() -> Bool {
        guard Cfg.snowballsEnabled else { return false }
        let team = buddies.filter { soloReady($0) && $0.windowPile == nil }.sorted { $0.x < $1.x }
        guard team.count >= 2 else { return false }
        let half = team.count / 2 + (team.count % 2 == 1 && Bool.random() ? 1 : 0)
        let edge = max(130, min(size.width * 0.27, (dockRect?.minX ?? size.width) - 34))
        let edgeR = min(size.width - 130, max(size.width * 0.73, (dockRect?.maxX ?? 0) + 34))
        let walls = [SnowWall(x: edge, team: -1), SnowWall(x: edgeR, team: 1)]
        for w in walls {
            w.node.yScale = 0.05
            w.node.run(.scaleY(to: 1, duration: 0.45))
            world.addChild(w.node)
        }
        for (i, b) in team.enumerated() {
            let left = i < half
            b.team = left ? -1 : 1
            let rank = CGFloat(left ? half - 1 - i : i - half), n = CGFloat(max(1, (left ? half : team.count - half) - 1))
            let room = (left ? edge : size.width - edgeR) - 42 - 26
            let off = 42 + rank * min(42, room / n)
            b.post = left ? edge - off : edgeR + off
            b.prefersDock = false
            b.action = .stroll
        }
        soloFight = SoloFight(until: t + 22, nextThrow: t + 2, walls: walls)
        return true
    }

    private func stepSoloFight() {
        guard var f = soloFight else { return }
        guard Cfg.dockBuddyEnabled, Cfg.snowballsEnabled else { endSoloFight(f, scored: false); return }
        if t >= f.until { endSoloFight(f, scored: true); return }
        for ball in balls where ball.team != 0 && ball.falling && !ball.markedForRemoval {
            guard let w = f.walls.first(where: { $0.team != ball.team }), w.hp > 0,
                  abs(ball.x - w.x) < 20 + ball.r * 0.5, ball.y - ball.r < w.top else { continue }
            poof(ball)
            ball.markedForRemoval = true
            w.hp -= 1
            w.node.run(.scaleY(to: max(0.12, CGFloat(w.hp) / 8), duration: 0.12))
        }
        if t >= f.nextThrow, t < f.until - 2 {
            f.nextThrow = t + rnd(0.25, 0.6)
            soloFight = f
            soloThrow()
        }
    }

    private func soloThrow() {
        guard let bt = ballTex, let st = speckTex,
              let b = buddies.filter({ $0.team != 0 && !$0.falling && $0 !== draggedBuddy && abs($0.x - $0.post) < 30 }).randomElement(),
              let target = buddies.filter({ $0.team == -b.team && $0 !== draggedBuddy }).randomElement() else { return }
        let from = CGPoint(x: b.x, y: b.y + 32)
        let dx = target.x + rnd(-34, 34) - from.x
        let time = max(0.95, min(1.7, abs(dx) / 620)) * rnd(0.95, 1.1)
        let dy = target.y + 18 - from.y
        b.dir = dx > 0 ? 1 : -1
        b.root.xScale = b.dir
        b.jellyWobbleT = 0.3
        b.pawF.run(.sequence([.rotate(toAngle: 1.2, duration: 0.09), .rotate(toAngle: -0.7, duration: 0.12), .rotate(toAngle: 0, duration: 0.14)]))
        let ball = Snowball(body: bt, specks: st)
        ball.r = rnd(8, 11)
        ball.x = from.x; ball.y = from.y
        ball.team = b.team
        ball.fromPeer = true
        ball.layout()
        ball.drop(vel: CGVector(dx: dx / time, dy: dy / time + Cfg.gravity * time / 2), burst: true)
        world.addChild(ball.node)
        balls.append(ball)
    }

    func noteTeamHit(by team: Int) {
        if team < 0 { soloFight?.left += 1 } else { soloFight?.right += 1 }
    }

    private func endSoloFight(_ f: SoloFight, scored: Bool) {
        soloFight = nil
        soloCooldown = rnd(60, 110)
        for w in f.walls {
            w.node.run(.sequence([.group([.scaleY(to: 0.05, duration: 0.5), .fadeOut(withDuration: 0.5)]), .removeFromParent()]))
        }
        let winner = f.left == f.right ? 0 : (f.left > f.right ? -1 : 1)
        if scored {
            // 奖杯放在赢的那一侧
            showBanner("\(winner < 0 ? "🏆 " : (winner == 0 ? "🤝 " : ""))\(f.left) : \(f.right)\(winner > 0 ? " 🏆" : "")")
        }
        for b in buddies where b.team != 0 {
            let won = b.team == winner
            b.team = 0
            standHere(b)
            guard scored, won, !b.falling, b !== draggedBuddy else { continue }
            b.vy = rnd(190, 270)
            b.falling = true
            spawnBurstParticles(at: CGPoint(x: b.x, y: b.y + 34), hearts: true)
        }
    }

    /// 守在自己那堵雪墙后面
    func stepFighter(_ b: SnowBuddy, _ dt: CGFloat) -> Bool {
        guard b.team != 0 else { return false }
        guard soloFight != nil else { b.team = 0; return false }
        guard !b.falling, b.wallSide == 0, b.windowPile == nil else { return false }
        b.prefersDock = false
        if walkBuddy(b, to: b.post, speed: 210, dt: dt) {
            b.dir = CGFloat(-b.team)
            b.root.xScale = b.dir
        }
        return true
    }
}
