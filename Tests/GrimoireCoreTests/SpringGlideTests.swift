import Testing
@testable import GrimoireCore

@Test func springGlideArrivesSoonWithoutABounce() {
    var glide = SpringGlide()
    glide.aim(at: 32)
    var path = [0.0]
    while glide.isActive, path.count < 200 {
        glide.advance(by: 1.0 / 60)
        path.append(glide.position)
    }
    #expect(path.last == 32)
    #expect(path.count < 15)
    #expect(zip(path, path.dropFirst()).allSatisfy { $0 < $1 })
}

@Test func springGlideMovesTheSameAtAnyFrameRate() {
    var slow = SpringGlide(), fast = SpringGlide()
    slow.aim(at: 400)
    fast.aim(at: 400)
    slow.advance(by: 1.0 / 60)
    for _ in 0..<2 { fast.advance(by: 1.0 / 120) }
    #expect(abs(slow.position - fast.position) < 0.001)
}

@Test func springGlideKeepsItsSpeedWhenTheTargetMoves() {
    var glide = SpringGlide()
    glide.aim(at: 32)
    for _ in 0..<3 { glide.advance(by: 1.0 / 60) }
    let before = glide.position
    glide.advance(by: 0.001)
    let speed = glide.position - before
    glide.aim(at: 64)
    let turn = glide.position
    glide.advance(by: 0.001)
    #expect(abs(glide.position - turn - speed) < speed * 0.1)
}
