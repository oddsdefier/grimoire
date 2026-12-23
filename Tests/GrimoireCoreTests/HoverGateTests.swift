import Testing
@testable import GrimoireCore

@Test func scrollSuppressesHoverAndWakesOnIntentionalMove() {
    var gate = HoverGate()
    gate.pointerEntered("row-a")
    #expect(gate.hoveredID == "row-a")

    // Scrolling clears the current row immediately.
    gate.scrolled(pointerX: 100, pointerY: 200, at: 1.0)
    #expect(gate.hoveredID == nil)
    #expect(gate.isSuppressed)

    // Rows passing under the pointer during scroll stay hidden.
    gate.pointerExited("row-a")
    gate.pointerEntered("row-b")
    gate.pointerExited("row-b")
    gate.pointerEntered("row-c")
    #expect(gate.hoveredID == nil)

    // Small mouse-wheel hand wobble during cooldown does not wake hover.
    gate.pointerMoved(x: 103, y: 202, at: 1.05)
    #expect(gate.hoveredID == nil)
    #expect(gate.isSuppressed)

    // Once settled, a deliberate move wakes hover on the row already under the pointer.
    gate.pointerMoved(x: 104, y: 200, at: 1.2)
    #expect(!gate.isSuppressed)
    #expect(gate.hoveredID == "row-c")
}

@Test func largeIntentionalMoveWakesHoverImmediatelyAfterScroll() {
    var gate = HoverGate()
    gate.scrolled(pointerX: 100, pointerY: 200, at: 1.0)
    gate.pointerEntered("row-b")

    gate.pointerMoved(x: 108, y: 200, at: 1.04)
    #expect(!gate.isSuppressed)
    #expect(gate.hoveredID == "row-b")
}

@Test func liveScrollKeepsHoverSuppressedUntilEndedAndMoved() {
    var gate = HoverGate()
    gate.pointerEntered("row-a")
    gate.setLiveScrolling(true, pointerX: 100, pointerY: 200, at: 1.0)
    #expect(gate.hoveredID == nil)

    gate.pointerEntered("row-b")
    // Even large pointer movement during active live scroll stays suppressed.
    gate.pointerMoved(x: 140, y: 200, at: 1.3)
    #expect(gate.hoveredID == nil)

    // Ending live scroll re-anchors at the current pointer position without popping hover.
    gate.setLiveScrolling(false, pointerX: 140, pointerY: 200, at: 1.4)
    #expect(gate.hoveredID == nil)

    // Moving past threshold after live scroll reveals the row under the pointer.
    gate.pointerMoved(x: 144, y: 200, at: 1.45)
    #expect(gate.hoveredID == "row-b")
}

@Test func leavingDuringScrollDoesNotResurrectStaleHover() {
    var gate = HoverGate()
    gate.pointerEntered("row-a")
    gate.scrolled(pointerX: 100, pointerY: 200, at: 1.0)
    gate.pointerExited("row-a")

    gate.pointerMoved(x: 120, y: 200, at: 1.3)
    #expect(!gate.isSuppressed)
    #expect(gate.hoveredID == nil)
}

@Test func overlappingEnterBeforeExitKeepsNewRow() {
    var gate = HoverGate()
    gate.pointerEntered("row-a")
    gate.pointerEntered("row-b")
    gate.pointerExited("row-a")
    #expect(gate.hoveredID == "row-b")
}
