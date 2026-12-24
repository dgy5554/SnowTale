import Cocoa
import SpriteKit

// MARK: - 跨屏冰滑梯：从上屏底边的糖果拱门跳进去，沿弯道滑到下屏地面，再在雪地上冲出一段
//
// 收放与交接沿用跨屏长梯的握手（CrossScreenLadder.swift），只是方向固定向下。

/// 滑道中心线（下屏坐标），按弧长取点
struct SlideTrack {
    private(set) var points: [CGPoint] = []
    private var dist: [CGFloat] = []
    let inward: CGFloat     // 朝屏幕中间的方向：+1 向右 / -1 向左
    let floor: CGFloat      // 出口所在的高度：地面为 0，也可以是 Dock 顶
    var length: CGFloat { dist.last ?? 0 }

    init(x: CGFloat, height: CGFloat, inward: CGFloat, reach: CGFloat, floor: CGFloat = 0) {
        self.inward = inward
        self.floor = floor
        let drop = height - floor
        let swing: CGFloat = 150, turns: CGFloat = drop > 700 ? 2.25 : (drop > 380 ? 1.25 : 0.25), bendY = floor + 62
        func add(_ off: CGFloat, _ y: CGFloat) {
            let p = CGPoint(x: x + inward * off, y: y)
            dist.append(points.last.map { dist.last! + hypot(p.x - $0.x, p.y - $0.y) } ?? 0)
            points.append(p)
        }
        for i in 0...150 {
            let u = CGFloat(i) / 150
            add(swing * (1 - cos(2 * .pi * turns * u)) / 2, height + (bendY - height) * u)
        }
        // 末段顺着原方向弯平，贴着地面出口
        let slope = (height - bendY) / (swing * .pi * turns)
        let start = CGPoint(x: swing / 2, y: bendY), endY = floor + 7
        let ctrl = CGPoint(x: start.x + (bendY - endY) / slope, y: endY)
        let end = CGPoint(x: ctrl.x + max(40, min(120, reach - ctrl.x)), y: endY)
        for i in 1...24 {
            let k = CGFloat(i) / 24, a = (1 - k) * (1 - k), b = 2 * k * (1 - k), c = k * k
            add(a * start.x + b * ctrl.x + c * end.x, a * start.y + b * ctrl.y + c * end.y)
        }
    }

    func at(_ s: CGFloat) -> (p: CGPoint, dir: CGVector) {
        let i = max(1, min(points.count - 1, dist.firstIndex { $0 >= s } ?? points.count - 1))
        let a = points[i - 1], b = points[i], seg = max(0.001, dist[i] - dist[i - 1])
        let k = max(0, min(1, (s - dist[i - 1]) / seg))
        return (CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k),
                CGVector(dx: (b.x - a.x) / seg, dy: (b.y - a.y) / seg))
    }
}

@MainActor enum SlideArt {
    /// 整条滑道只画一次成贴图，运行时就是一个精灵
    static func trackNode(_ track: SlideTrack, height: CGFloat) -> SKSpriteNode {
        let xs = track.points.map { $0.x }
        let minX = xs.min()! - 26, width = xs.max()! - xs.min()! + 52
        let tex = LadderArt.texture(CGSize(width: width, height: height)) { ctx in
            ctx.translateBy(x: -minX, y: 0)
            ctx.setLineJoin(.round)
            func stroke(_ w: CGFloat, _ c: CGColor, cap: CGLineCap = .round, dash: [CGFloat] = []) {
                ctx.setLineCap(cap); ctx.setLineDash(phase: 0, lengths: dash)
                ctx.setLineWidth(w); ctx.setStrokeColor(c)
                ctx.move(to: CGPoint(x: track.points[0].x, y: height + 20))
                for p in track.points { ctx.addLine(to: p) }
                ctx.strokePath()
            }
            stroke(33, CGColor(red: 0.16, green: 0.34, blue: 0.58, alpha: 0.55))
            stroke(30, CGColor(red: 0.97, green: 0.98, blue: 1.00, alpha: 1))
            stroke(30, CGColor(red: 0.88, green: 0.18, blue: 0.24, alpha: 1), cap: .butt, dash: [9, 13])
            stroke(22, CGColor(red: 0.38, green: 0.68, blue: 0.92, alpha: 1))
            stroke(18, CGColor(red: 0.66, green: 0.87, blue: 0.99, alpha: 1))
            stroke(8, CGColor(red: 0.86, green: 0.96, blue: 1.00, alpha: 1))
            stroke(2, CGColor(red: 1, green: 1, blue: 1, alpha: 0.95), dash: [22, 30])
        }
        let n = SKSpriteNode(texture: tex, size: CGSize(width: width, height: height))
        n.anchorPoint = .zero
        n.position = CGPoint(x: minX, y: 0)
        return n
    }

    static let gate = LadderArt.texture(CGSize(width: 76, height: 92)) { ctx in
        let arch = CGMutablePath()
        arch.move(to: CGPoint(x: 12, y: 0)); arch.addLine(to: CGPoint(x: 12, y: 46))
        arch.addArc(center: CGPoint(x: 38, y: 46), radius: 26, startAngle: .pi, endAngle: 0, clockwise: true)
        arch.addLine(to: CGPoint(x: 64, y: 0))
        // 洞口的冰面
        ctx.setFillColor(CGColor(red: 0.38, green: 0.68, blue: 0.92, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 14, y: -11, width: 48, height: 24))
        ctx.setFillColor(CGColor(red: 0.74, green: 0.91, blue: 1.00, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 20, y: -9, width: 36, height: 17))
        for (w, c, dash) in [(10, CGColor(red: 0.55, green: 0.10, blue: 0.16, alpha: 0.6), []),
                             (8, CGColor(red: 1, green: 1, blue: 1, alpha: 1), []),
                             (8, CGColor(red: 0.88, green: 0.18, blue: 0.24, alpha: 1), [7, 9])] as [(CGFloat, CGColor, [CGFloat])] {
            ctx.setLineWidth(w); ctx.setStrokeColor(c); ctx.setLineDash(phase: 0, lengths: dash)
            ctx.addPath(arch); ctx.strokePath()
        }
        // 拱顶金星
        ctx.setFillColor(CGColor(red: 0.98, green: 0.84, blue: 0.32, alpha: 1))
        for i in 0..<10 {
            let a = CGFloat(i) * .pi / 5 + .pi / 2, r: CGFloat = i % 2 == 0 ? 11 : 4.8
            let p = CGPoint(x: 38 + cos(a) * r, y: 77 + sin(a) * r)
            if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
        }
        ctx.closePath(); ctx.fillPath()
    }
}

extension SnowScene {
    /// 放下本屏那一半：下屏是整条滑道，上屏是入口拱门
    func placeSlide(x: CGFloat, isLower: Bool, peer: String, isSource: Bool) {
        crossLadder?.node.removeFromParent()
        let root = SKNode()
        root.zPosition = 8.4
        var track: SlideTrack?
        if isLower {
            let inward: CGFloat = x < size.width / 2 ? 1 : -1
            let reach = dockRect.map { (inward > 0 ? $0.minX - x : x - $0.maxX) - 14 } ?? 400
            let tr = SlideTrack(x: x, height: size.height, inward: inward, reach: reach)
            root.addChild(SlideArt.trackNode(tr, height: size.height))
            track = tr
        } else {
            let g = SKSpriteNode(texture: SlideArt.gate, size: CGSize(width: 76, height: 92))
            g.anchorPoint = CGPoint(x: 0.5, y: 0)
            g.position = CGPoint(x: x, y: 0)
            root.addChild(g)
        }
        root.alpha = 0
        root.run(.fadeIn(withDuration: 0.4))
        world.addChild(root)
        crossLadder = CrossLadder(node: root, x: x, peer: peer, isSource: isSource, isSlide: true, track: track)
    }

    func stepSlider(_ b: SnowBuddy, _ climb: CrossClimb, _ slide: CrossLadder, _ dt: CGFloat) {
        var c = climb
        defer { b.root.xScale = b.dir; b.root.position = CGPoint(x: b.x, y: b.y) }

        // 上屏：原地一跳，钻进洞口
        guard c.arriving, let track = slide.track else {
            if c.s == 0 { c.s = 1; c.v = 215 }
            c.v -= 640 * dt
            b.x = c.x
            b.y += c.v * dt
            b.body.position = .zero
            b.body.zRotation = 0
            b.pawF.zRotation = 1.1
            if !c.handed && c.v < 0 && b.y <= 0 {
                c.handed = true
                SnowIPC.postPortal([
                    "type": "climb", "targetScreen": c.peer, "kind": b.kind.rawValue, "dir": Double(b.dir),
                    "up": false, "v": Double(-c.v)
                ])
            }
            b.climb = c
            if b.y <= -56 { removeBuddyForPortal(b) }
            return
        }

        if c.phase == .climb {
            let here = track.at(c.s)
            c.v = max(150, c.v + (-here.dir.dy * 640 - c.v * 0.95) * dt)
            c.s += c.v * dt
            let now = track.at(c.s)
            b.x = now.p.x
            b.y = now.p.y
            if abs(now.dir.dx) > 0.2 { b.dir = now.dir.dx > 0 ? 1 : -1 }
            // 坐着往后仰，双手举高
            let lean = abs(now.dir.dx) * 0.55
            b.body.zRotation += (lean - b.body.zRotation) * min(1, dt * 12)
            b.body.position = CGPoint(x: 0, y: -3)
            b.pawF.zRotation = 1.15 + sin(t * 22) * 0.22
            if CGFloat.random(in: 0...1) < dt * 13 {
                spawnClump(at: CGPoint(x: b.x - now.dir.dx * 10, y: b.y + 5),
                           vel: CGVector(dx: -now.dir.dx * 70 + rnd(-35, 35), dy: rnd(30, 90)),
                           sourceID: -3, discardOnLanding: true)
            }
            if c.s >= track.length {
                c.phase = .glide
                c.v = track.inward * max(260, c.v)
                b.dir = track.inward
                spawnBurstParticles(at: CGPoint(x: b.x, y: b.y + 16), hearts: false)
            }
            b.climb = c
            return
        }

        // 冲出滑道：贴着雪地滑行，慢慢停下，不冲进 Dock
        let onDock = track.floor > 0
        let gy = onDock ? track.floor : ground?.topY ?? 0
        b.x += c.v * dt
        c.v *= exp(-2.1 * dt)
        b.y += (gy - b.y) * min(1, dt * 14)
        var lo: CGFloat = 24, hi = size.width - 24
        if onDock, let d = dockPile {
            lo = d.minX + 20; hi = max(lo, d.minX + d.width - 20)
        } else if let d = dockRect, b.x < d.minX || b.x > d.maxX || !soloMode { if b.x < d.midX { hi = max(lo, d.minX - 18) } else { lo = min(hi, d.maxX + 18) } }
        let blocked = b.x <= lo && c.v < 0 || b.x >= hi && c.v > 0
        b.x = max(lo, min(hi, b.x))
        b.body.zRotation *= exp(-2.5 * dt)
        b.pawF.zRotation = 0.9
        if CGFloat.random(in: 0...1) < dt * 26 * min(1, abs(c.v) / 220) {
            spawnClump(at: CGPoint(x: b.x + b.dir * 8, y: b.y + 4),
                       vel: CGVector(dx: b.dir * rnd(20, 90), dy: rnd(50, 120)),
                       sourceID: -3, discardOnLanding: true)
        }
        b.climb = c
        if blocked || abs(c.v) < 45 { landFromCrossing(b, onDock: onDock && dockPile != nil) }
    }
}
