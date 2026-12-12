import Testing
import NamePingCore

@Test func quietModeTransitionsFromBothStates() {
    for initial in [QuietMode.off, .armed] {
        for listening in [false, true] {
            for (event, expected) in [(QuietMode.Event.userToggled(on: true), listening),
                                      (.userToggled(on: false), false), (.mention, false), (.listeningStopped, false)] {
                var mode = initial
                mode.handle(event, listening: listening)
                #expect(mode == (expected ? .armed : .off))
                #expect(mode.zoomMuted == expected)
            }
        }
    }
}
