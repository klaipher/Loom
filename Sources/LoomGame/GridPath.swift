import Foundation

@safe struct LoomPathHeap {
    private(set) var nodes: UnsafeMutablePointer<Int32>
    private(set) var scores: UnsafeMutablePointer<Float>
    private(set) var costs: UnsafeMutablePointer<Float>
    private(set) var count = 0
    private(set) var capacity: Int
    var isEmpty: Bool { count == 0 }

    init(capacity requested: Int) {
        let size = max(16, requested)
        unsafe nodes = .allocate(capacity: size)
        unsafe scores = .allocate(capacity: size)
        unsafe costs = .allocate(capacity: size)
        capacity = size
    }

    func deallocate() {
        unsafe nodes.deallocate()
        unsafe scores.deallocate()
        unsafe costs.deallocate()
    }

    @inline(__always)
    mutating func removeAll() {
        count = 0
    }

    mutating func reserve(_ needed: Int) {
        guard needed > capacity else { return }
        let size = max(needed, capacity * 2)
        let newNodes = UnsafeMutablePointer<Int32>.allocate(capacity: size)
        let newScores = UnsafeMutablePointer<Float>.allocate(capacity: size)
        let newCosts = UnsafeMutablePointer<Float>.allocate(capacity: size)
        unsafe newNodes.update(from: nodes, count: count)
        unsafe newScores.update(from: scores, count: count)
        unsafe newCosts.update(from: costs, count: count)
        deallocate()
        unsafe nodes = unsafe newNodes
        unsafe scores = unsafe newScores
        unsafe costs = unsafe newCosts
        capacity = size
    }

    @inline(__always)
    private static func precedes(_ scoreA: Float, _ costA: Float, _ nodeA: Int32, _ scoreB: Float, _ costB: Float, _ nodeB: Int32) -> Bool {
        if scoreA != scoreB { return scoreA < scoreB }
        if costA != costB { return costA > costB }
        return nodeA < nodeB
    }

    @inline(__always)
    mutating func push(node: Int32, score: Float, cost: Float) {
        if count == capacity { reserve(count + 1) }
        var index = count
        count += 1
        while index > 0 {
            let parent = (index - 1) >> 1
            if unsafe !Self.precedes(score, cost, node, scores[parent], costs[parent], nodes[parent]) { break }
            unsafe nodes[index] = unsafe nodes[parent]
            unsafe scores[index] = unsafe scores[parent]
            unsafe costs[index] = unsafe costs[parent]
            index = parent
        }
        unsafe nodes[index] = node
        unsafe scores[index] = score
        unsafe costs[index] = cost
    }

    @inline(__always)
    mutating func pop() -> (node: Int32, cost: Float) {
        let topNode = unsafe nodes[0]
        let topCost = unsafe costs[0]
        count -= 1
        if count > 0 {
            let node = unsafe nodes[count]
            let score = unsafe scores[count]
            let cost = unsafe costs[count]
            var index = 0
            while true {
                let left = index * 2 + 1
                if left >= count { break }
                var child = left
                let right = left + 1
                if unsafe right < count && Self.precedes(scores[right], costs[right], nodes[right], scores[left], costs[left], nodes[left]) {
                    child = right
                }
                if unsafe !Self.precedes(scores[child], costs[child], nodes[child], score, cost, node) { break }
                unsafe nodes[index] = unsafe nodes[child]
                unsafe scores[index] = unsafe scores[child]
                unsafe costs[index] = unsafe costs[child]
                index = child
            }
            unsafe nodes[index] = node
            unsafe scores[index] = score
            unsafe costs[index] = cost
        }
        return (topNode, topCost)
    }
}

public final class LoomGridPathfinder {
    /// The search state of one grid cell, together: A* reads all of it at the same index.
    private struct Cell {
        var g: Float = 0
        var parent: Int32 = 0
        var open: UInt32 = 0
        var closed: UInt32 = 0
    }

    public static let maxCells = 1 << 20
    public static let blockedValue: UInt8 = 255

    public private(set) var lastExpanded: Int = 0

    private var cellCapacity = 0
    private var scratch: [Cell] = []
    private var generation: UInt32 = 0
    private var heap: LoomPathHeap

    public init() {
        heap = LoomPathHeap(capacity: 64)
    }

    deinit {
        heap.deallocate()
    }

    var scratchCapacities: [Int] {
        [cellCapacity, heap.capacity]
    }

    private func ensureCells(_ cellCount: Int) {
        guard cellCount > cellCapacity else { return }
        scratch = [Cell](repeating: Cell(), count: cellCount)
        cellCapacity = cellCount
        generation = 0
        heap.reserve(min(cellCount * 2, 1 << 16))
    }

    private func nextGeneration() -> UInt32 {
        if generation == UInt32.max {
            scratch = [Cell](repeating: Cell(), count: cellCapacity)
            generation = 0
        }
        generation += 1
        return generation
    }

    static func validGrid(width: Int, height: Int, count: Int) -> Bool {
        guard width > 0, height > 0, width <= maxCells, height <= maxCells else { return false }
        let cells = width * height
        return cells <= maxCells && count == cells
    }

    public func findPath(width: Int, height: Int, blocked: [UInt8], from: SIMD2<Int32>, to: SIMD2<Int32>, diagonal: Bool = true, smooth: Bool = false, maxExpanded: Int = 1 << 20, into path: inout [SIMD2<Int32>]) -> Bool {
        findPath(width: width, height: height, blocked: blocked.span, from: from, to: to, diagonal: diagonal, smooth: smooth, maxExpanded: maxExpanded, into: &path)
    }

    package func findPath(width: Int, height: Int, blocked cells: Span<UInt8>, from: SIMD2<Int32>, to: SIMD2<Int32>, diagonal: Bool, smooth: Bool, maxExpanded: Int, into path: inout [SIMD2<Int32>]) -> Bool {
        path.removeAll(keepingCapacity: true)
        lastExpanded = 0
        guard Self.validGrid(width: width, height: height, count: cells.count) else { return false }
        let startX = Int(from.x), startY = Int(from.y), goalX = Int(to.x), goalY = Int(to.y)
        guard startX >= 0, startX < width, startY >= 0, startY < height else { return false }
        guard goalX >= 0, goalX < width, goalY >= 0, goalY < height else { return false }
        let start = startY * width + startX
        let goal = goalY * width + goalX
        guard cells[start] != Self.blockedValue, cells[goal] != Self.blockedValue else { return false }
        if start == goal {
            path.append(from)
            return true
        }

        let cellCount = width * height
        ensureCells(cellCount)
        let stamp = nextGeneration()
        // The scratch is moved into a local for the search: unique storage, so writes through the span never copy.
        var storage: [Cell] = []
        swap(&storage, &scratch)
        var queue = heap
        defer {
            swap(&storage, &scratch)
            heap = queue
        }
        queue.removeAll()

        let diagonalStep: Float = 1.4142135
        let diagonalExtra: Float = diagonalStep - 1
        let limit = max(0, maxExpanded)
        let directions = diagonal ? 8 : 4

        @inline(__always) func heuristic(_ x: Int, _ y: Int) -> Float {
            let dx = abs(x - goalX), dy = abs(y - goalY)
            if diagonal {
                return Float(max(dx, dy)) + diagonalExtra * Float(min(dx, dy))
            }
            return Float(dx + dy)
        }

        var found = false
        var expanded = 0
        do {
            var grid = storage.mutableSpan
            grid[start].g = 0
            grid[start].parent = -1
            grid[start].open = stamp
            queue.push(node: Int32(clamping: start), score: heuristic(startX, startY), cost: 0)

            while !queue.isEmpty {
                let (node, nodeCost) = queue.pop()
                let current = Int(node)
                if grid[current].closed == stamp || nodeCost > grid[current].g { continue }
                grid[current].closed = stamp
                expanded += 1
                if expanded > limit { break }
                if current == goal {
                    found = true
                    break
                }
                let y = current / width
                let x = current - y * width
                for direction in 0..<directions {
                    let offsetX: Int, offsetY: Int
                    switch direction {
                    case 0: offsetX = 1; offsetY = 0
                    case 1: offsetX = -1; offsetY = 0
                    case 2: offsetX = 0; offsetY = 1
                    case 3: offsetX = 0; offsetY = -1
                    case 4: offsetX = 1; offsetY = 1
                    case 5: offsetX = -1; offsetY = 1
                    case 6: offsetX = 1; offsetY = -1
                    default: offsetX = -1; offsetY = -1
                    }
                    let nx = x + offsetX, ny = y + offsetY
                    if nx < 0 || nx >= width || ny < 0 || ny >= height { continue }
                    let next = ny * width + nx
                    let value = cells[next]
                    if value == Self.blockedValue || grid[next].closed == stamp { continue }
                    var step: Float = 1
                    if direction >= 4 {
                        if cells[y * width + nx] == Self.blockedValue || cells[ny * width + x] == Self.blockedValue { continue }
                        step = diagonalStep
                    }
                    let nextCost = nodeCost + step * (1 + Float(value) * 0.0625)
                    if grid[next].open != stamp || nextCost < grid[next].g {
                        grid[next].open = stamp
                        grid[next].g = nextCost
                        grid[next].parent = node
                        queue.push(node: Int32(clamping: next), score: nextCost + heuristic(nx, ny), cost: nextCost)
                    }
                }
            }
        }
        lastExpanded = expanded
        guard found else { return false }

        var current = goal
        var steps = 0
        while current >= 0 && current < cellCount && steps < cellCount {
            let y = current / width
            path.append(SIMD2<Int32>(Int32(clamping: current - y * width), Int32(clamping: y)))
            current = Int(storage[current].parent)
            steps += 1
        }
        guard path.last == from else {
            path.removeAll(keepingCapacity: true)
            return false
        }
        path.reverse()

        if smooth && path.count > 2 {
            var write = 1
            var anchor = path[0]
            var index = 1
            let last = path.count - 1
            while index < last {
                if !Self.lineIsClear(cells: cells, width: width, height: height, from: anchor, to: path[index + 1]) {
                    path[write] = path[index]
                    anchor = path[index]
                    write += 1
                }
                index += 1
            }
            path[write] = path[last]
            write += 1
            path.removeLast(path.count - write)
        }
        return true
    }

    static func lineIsClear(cells: Span<UInt8>, width: Int, height: Int, from: SIMD2<Int32>, to: SIMD2<Int32>) -> Bool {
        var x = Int(from.x), y = Int(from.y)
        let endX = Int(to.x), endY = Int(to.y)
        @inline(__always) func walkable(_ cx: Int, _ cy: Int) -> Bool {
            cx >= 0 && cx < width && cy >= 0 && cy < height && cells[cy * width + cx] != blockedValue
        }
        guard (0..<width).contains(endX), (0..<height).contains(endY), walkable(x, y) else { return false }
        if y == endY {
            let first = y * width + min(x, endX)
            let run = cells.extracting(first ..< first + abs(endX - x) + 1)
            return run.withUnsafeBufferPointer { row in
                guard let start = row.baseAddress else { return true }
                return unsafe memchr(start, Int32(truncatingIfNeeded: blockedValue), row.count) == nil
            }
        }
        if x == endX {
            let first = min(y, endY) * width + x
            let last = max(y, endY) * width + x
            for index in stride(from: first, through: last, by: width) {
                if cells[index] == blockedValue { return false }
            }
            return true
        }
        let dx = abs(endX - x), dy = abs(endY - y)
        let stepX = endX > x ? 1 : -1, stepY = endY > y ? 1 : -1
        var ix = 0, iy = 0
        while ix < dx || iy < dy {
            let decision = (1 + 2 * ix) * dy - (1 + 2 * iy) * dx
            if decision == 0 {
                if !walkable(x + stepX, y) || !walkable(x, y + stepY) { return false }
                x += stepX
                y += stepY
                ix += 1
                iy += 1
            } else if decision < 0 {
                x += stepX
                ix += 1
            } else {
                y += stepY
                iy += 1
            }
            if !walkable(x, y) { return false }
        }
        return true
    }

    public static func lineIsClear(width: Int, height: Int, blocked: [UInt8], from: SIMD2<Int32>, to: SIMD2<Int32>) -> Bool {
        guard validGrid(width: width, height: height, count: blocked.count) else { return false }
        return lineIsClear(cells: blocked.span, width: width, height: height, from: from, to: to)
    }
}
