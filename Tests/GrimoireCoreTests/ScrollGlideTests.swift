import Testing
@testable import GrimoireCore

@Test func scrollGlideCoversTheFullDistanceAndSlowsDown() {
    var glide = ScrollGlide()
    glide.add(400)
    var moves: [Double] = []
    while glide.isActive, moves.count < 200 { moves.append(glide.advance(by: 1.0 / 60)) }
    #expect(abs(moves.reduce(0, +) - 400) < 0.001)
    #expect(moves.count < 40)
    #expect(moves[0] > moves[5] && moves[5] > moves[10])
}

@Test func scrollGlideMovesTheSameAtAnyFrameRate() {
    var slow = ScrollGlide(), fast = ScrollGlide()
    slow.add(400)
    fast.add(400)
    _ = slow.advance(by: 1.0 / 60)
    for _ in 0..<2 { _ = fast.advance(by: 1.0 / 120) }
    #expect(abs(slow.remaining - fast.remaining) < 0.001)
}

@Test func scrollGlideAddsHeldKeysAndTurnsAtOnce() {
    var glide = ScrollGlide()
    glide.add(40)
    glide.add(40)
    #expect(glide.remaining == 80)
    glide.add(-40)
    #expect(glide.remaining == -40)
    glide.stop()
    #expect(!glide.isActive)
}
