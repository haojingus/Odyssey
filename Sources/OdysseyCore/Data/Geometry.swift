// 判定框与向量。坐标系见 docs/02-实现规格书.md §3.1 / §7.1：
// 原点 = 锚点（画布底边中点），单位 = 逻辑像素，y 轴向上为正。
// (x, y) 是框的左下角相对锚点的偏移。

public struct Box: Codable, Equatable, Sendable {
    public var x: Int, y: Int, w: Int, h: Int
    public init(x: Int, y: Int, w: Int, h: Int) { (self.x, self.y, self.w, self.h) = (x, y, w, h) }

    public var minX: Int { x }
    public var maxX: Int { x + w }
    public var minY: Int { y }
    public var maxY: Int { y + h }

    /// 按朝向翻转：素材统一朝右，朝左时判定框的 x 分量取反（§3.1）
    public func mirrored(facing: Int) -> Box {
        facing >= 0 ? self : Box(x: -(x + w), y: y, w: w, h: h)
    }

    /// 平移到世界坐标（锚点位于 (ax, az)，az 为离地高度）
    public func translated(ax: Double, az: Double) -> (minX: Double, maxX: Double, minZ: Double, maxZ: Double) {
        (ax + Double(x), ax + Double(x + w), az + Double(y), az + Double(y + h))
    }

    /// XZ 平面 AABB 相交（§6.1 条件 2）。纵深 y 是独立条件，不在这里判断。
    public static func overlapXZ(_ a: Box, ax: Double, az: Double,
                                 _ b: Box, bx: Double, bz: Double) -> Bool {
        let p = a.translated(ax: ax, az: az), q = b.translated(ax: bx, az: bz)
        return p.minX < q.maxX && q.minX < p.maxX && p.minZ < q.maxZ && q.minZ < p.maxZ
    }
}

public struct Knock: Codable, Equatable, Sendable {
    public var x: Double
    public var z: Double
    public init(x: Double, z: Double) { self.x = x; self.z = z }
}

public struct CanvasInfo: Codable, Equatable, Sendable {
    public var w: Int, h: Int, scale: Int
}
