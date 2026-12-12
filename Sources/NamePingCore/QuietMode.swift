/// Local to one listening session. Only an explicit toggle can silence Zoom.
public enum QuietMode: Sendable {
    case off, armed

    public enum Event: Sendable {
        case userToggled(on: Bool)
        case mention
        case listeningStopped
    }

    public var zoomMuted: Bool { self == .armed }

    public mutating func handle(_ event: Event, listening: Bool) {
        switch event {
        case .userToggled(let on): self = on && listening ? .armed : .off
        case .mention, .listeningStopped: self = .off
        }
    }
}
