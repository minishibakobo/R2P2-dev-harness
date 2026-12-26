// 群れの実験: 粒の数を 16〜100 万に変えて、列を CPU で回す (1 core、全 core) のと、GPU に頼むのを並べる。
// 1 行の数は、粒 1 個を 1 歩進める時間 (ns)。steps は 1 回に頼む歩数 (1 は「毎コマ頼む」形)。答えは毎回 CPU と突き合わせる
import Foundation
import Metal

let source = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let device = MTLCreateSystemDefaultDevice()!
let queue = device.makeCommandQueue()!
let began = DispatchTime.now().uptimeNanoseconds
let library = try! device.makeLibrary(source: source, options: nil)
let pipeline = try! device.makeComputePipelineState(function: library.makeFunction(name: "herd_step")!)
print("device \(device.name), unified memory \(device.hasUnifiedMemory), shader ready in \((DispatchTime.now().uptimeNanoseconds - began) / 1000) us")

func columns(_ n: Int) -> (MTLBuffer, MTLBuffer, MTLBuffer) {
  let xs = device.makeBuffer(length: n * 8, options: .storageModeShared)!
  let vs = device.makeBuffer(length: n * 8, options: .storageModeShared)!
  let trap = device.makeBuffer(length: n, options: .storageModeShared)!
  let x = xs.contents().bindMemory(to: Int64.self, capacity: n)
  let v = vs.contents().bindMemory(to: Int64.self, capacity: n)
  var r: UInt32 = 1
  for i in 0..<n {
    r = (r &* 1103 &+ 12345) & 65535
    x[i] = Int64(r & 1023)
    r = (r &* 1103 &+ 12345) & 65535
    v[i] = Int64((r >> 4) & 127) - 63
  }
  memset(trap.contents(), 0, n)
  return (xs, vs, trap)
}

typealias Columns = (MTLBuffer, MTLBuffer, MTLBuffer)
func cpu(_ c: Columns, _ from: Int, _ to: Int, _ steps: Int) {
  herd_cpu(c.0.contents().assumingMemoryBound(to: Int64.self), c.1.contents().assumingMemoryBound(to: Int64.self),
           c.2.contents().assumingMemoryBound(to: UInt8.self), UInt32(from), UInt32(to), UInt32(steps))
}
let cores = ProcessInfo.processInfo.activeProcessorCount
func allCores(_ c: Columns, _ n: Int, _ steps: Int) {
  DispatchQueue.concurrentPerform(iterations: cores) { k in cpu(c, n * k / cores, n * (k + 1) / cores, steps) }
}
func gpu(_ c: Columns, _ n: Int, _ steps: Int) {
  let command = queue.makeCommandBuffer()!
  let encoder = command.makeComputeCommandEncoder()!
  encoder.setComputePipelineState(pipeline)
  encoder.setBuffer(c.0, offset: 0, index: 0)
  encoder.setBuffer(c.1, offset: 0, index: 1)
  encoder.setBuffer(c.2, offset: 0, index: 2)
  var s = UInt32(steps)
  encoder.setBytes(&s, length: 4, index: 3)
  encoder.dispatchThreads(MTLSize(width: n, height: 1, depth: 1),
                          threadsPerThreadgroup: MTLSize(width: min(n, pipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
  encoder.endEncoding()
  command.commit()
  command.waitUntilCompleted()
  if let error = command.error { fatalError("\(error)") }
}

// 一番速い回 (約 0.1 秒か 200 回まで)
func best(_ n: Int, _ steps: Int, _ run: (Columns) -> Void) -> (Double, Columns) {
  var fastest = UInt64.max, total: UInt64 = 0, times = 0, last = columns(n)
  while times < 3 || (total < 100_000_000 && times < 200) {
    last = columns(n)
    let t = DispatchTime.now().uptimeNanoseconds
    run(last)
    let spent = DispatchTime.now().uptimeNanoseconds - t
    fastest = min(fastest, spent); total += spent; times += 1
  }
  return (Double(fastest) / Double(n * steps), last)
}
func same(_ a: Columns, _ b: Columns, _ n: Int) -> Bool {
  memcmp(a.0.contents(), b.0.contents(), n * 8) == 0 && memcmp(a.1.contents(), b.1.contents(), n * 8) == 0 && memcmp(a.2.contents(), b.2.contents(), n) == 0
}

func pad(_ s: String) -> String { String(repeating: " ", count: max(0, 11 - s.count)) + s }
print(["count", "steps", "1 core", "\(cores) cores", "GPU", "fastest"].map(pad).joined())
for steps in [1, 64] {
  for n in [16, 256, 1024, 4096, 16_384, 65_536, 262_144, 1_048_576] {
    let (one, a) = best(n, steps) { cpu($0, 0, n, steps) }
    let (all, b) = best(n, steps) { allCores($0, n, steps) }
    let (g, c) = best(n, steps) { gpu($0, n, steps) }
    guard same(a, b, n), same(a, c, n) else { fatalError("the answers differ at \(n)") }
    let winner = g <= min(one, all) ? "GPU" : (all < one ? "all cores" : "1 core")
    print(([String(n), String(steps)] + [one, all, g].map { String(format: "%.3f", $0) } + [winner]).map(pad).joined())
  }
}
