// 群れの実験: 粒の数を 16〜100 万に変えて、`ps.each { |p| ... }` を群れとして CPU で回す (1 core、全 core) のと、GPU に頼むのを並べる。
// 1 行の数は、粒 1 個を 1 歩進める時間 (ns)。steps は 1 回に頼む歩数 (1 は「毎コマ頼む」形)。欄の列は CPU と GPU で同じ記憶、新しい値は別の列に書いて入れ替える。
// 答えは毎回 CPU と突き合わせる
import Foundation
import Metal

let source = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let device = MTLCreateSystemDefaultDevice()!
let queue = device.makeCommandQueue()!
let began = DispatchTime.now().uptimeNanoseconds
let library = try! device.makeLibrary(source: source, options: nil)
let pipeline = try! device.makeComputePipelineState(function: library.makeFunction(name: "each_P_kernel")!)
print("device \(device.name), unified memory \(device.hasUnifiedMemory), shader ready in \((DispatchTime.now().uptimeNanoseconds - began) / 1000) us")

// 今の列と、次の列 (x、v)、やり直しの印
final class Columns {
  var now: [MTLBuffer], next: [MTLBuffer]
  let trap: MTLBuffer
  init(_ n: Int) {
    let column = { device.makeBuffer(length: n * 8, options: .storageModeShared)! }
    now = [column(), column()]
    next = [column(), column()]
    trap = device.makeBuffer(length: n, options: .storageModeShared)!
    let x = Columns.longs(now[0]), v = Columns.longs(now[1])
    var r: UInt32 = 1
    for i in 0..<n {
      r = (r &* 1103 &+ 12345) & 65535
      x[i] = Int(r & 1023)
      r = (r &* 1103 &+ 12345) & 65535
      v[i] = Int((r >> 4) & 127) - 63
    }
    for b in next { memset(b.contents(), 0, n * 8) } // 初めて触る手間を、測る前に済ませる
    memset(trap.contents(), 0, n)
  }
  static func longs(_ b: MTLBuffer) -> UnsafeMutablePointer<Int> { b.contents().assumingMemoryBound(to: Int.self) }
  func swap() { (now, next) = (next, now) }
  func step(_ from: Int, _ to: Int) {
    each_P_run(Columns.longs(now[0]), Columns.longs(now[1]), Columns.longs(next[0]), Columns.longs(next[1]),
               trap.contents().assumingMemoryBound(to: UInt8.self), nil, UInt32(from), UInt32(to))
  }
}

let cores = ProcessInfo.processInfo.activeProcessorCount
func cpu(_ c: Columns, _ n: Int, _ steps: Int) {
  for _ in 0..<steps { c.step(0, n); c.swap() }
}
func allCores(_ c: Columns, _ n: Int, _ steps: Int) {
  for _ in 0..<steps {
    DispatchQueue.concurrentPerform(iterations: cores) { k in c.step(n * k / cores, n * (k + 1) / cores) }
    c.swap()
  }
}
func gpu(_ c: Columns, _ n: Int, _ steps: Int) {
  let command = queue.makeCommandBuffer()!
  let encoder = command.makeComputeCommandEncoder()! // 既定は順に走る (前の歩が終わってから次)
  encoder.setComputePipelineState(pipeline)
  encoder.setBuffer(c.trap, offset: 0, index: 4)
  for _ in 0..<steps {
    for (i, b) in (c.now + c.next).enumerated() { encoder.setBuffer(b, offset: 0, index: i) }
    encoder.dispatchThreads(MTLSize(width: n, height: 1, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: min(n, pipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
    c.swap()
  }
  encoder.endEncoding()
  command.commit()
  command.waitUntilCompleted()
  if let error = command.error { fatalError("\(error)") }
}

// 一番速い回 (約 0.1 秒か 200 回まで)
func best(_ n: Int, _ steps: Int, _ run: (Columns) -> Void) -> (Double, Columns) {
  var fastest = UInt64.max, total: UInt64 = 0, times = 0, last = Columns(n)
  while times < 3 || (total < 100_000_000 && times < 200) {
    last = Columns(n)
    let t = DispatchTime.now().uptimeNanoseconds
    run(last)
    let spent = DispatchTime.now().uptimeNanoseconds - t
    fastest = min(fastest, spent); total += spent; times += 1
  }
  return (Double(fastest) / Double(n * steps), last)
}
func same(_ a: Columns, _ b: Columns, _ n: Int) -> Bool {
  zip(a.now + [a.trap], b.now + [b.trap]).enumerated().allSatisfy { i, p in memcmp(p.0.contents(), p.1.contents(), i < 2 ? n * 8 : n) == 0 }
}

func pad(_ s: String) -> String { String(repeating: " ", count: max(0, 11 - s.count)) + s }
print(["count", "steps", "1 core", "\(cores) cores", "GPU", "fastest"].map(pad).joined())
for steps in [1, 64] {
  for n in [16, 256, 1024, 4096, 16_384, 65_536, 262_144, 1_048_576] {
    let (one, a) = best(n, steps) { cpu($0, n, steps) }
    let (all, b) = best(n, steps) { allCores($0, n, steps) }
    let (g, c) = best(n, steps) { gpu($0, n, steps) }
    guard same(a, b, n), same(a, c, n) else { fatalError("the answers differ at \(n)") }
    let winner = g <= min(one, all) ? "GPU" : (all < one ? "all cores" : "1 core")
    print(([String(n), String(steps)] + [one, all, g].map { String(format: "%.3f", $0) } + [winner]).map(pad).joined())
  }
}
