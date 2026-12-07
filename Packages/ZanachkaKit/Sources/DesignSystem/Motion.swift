import SwiftUI

/// The app's one set of timings. Motion answers an event once, then stays still; Reduce Motion gets `fade` or nothing.
/// The rosette's draw-in, wave and sync turn keep their own agreed timings.
public enum Motion {
    /// Taps and small state changes: a lobe picked, a section opened, a page settling, a scroll to a day.
    public static let quick = Animation.smooth(duration: 0.25)
    /// Changing amounts and replaced text.
    public static let value = Animation.smooth(duration: 0.35)
    /// Drawings that fill or grow once on open or a data change: rosette lobes, jars, chart bars.
    public static let reveal = Animation.smooth(duration: 0.8)
    /// The lock screen's blur and tint clearing after unlocking.
    public static let unveil = Animation.smooth(duration: 0.45)
    /// What Reduce Motion gets where a change still needs a cue.
    public static let fade = Animation.easeInOut(duration: 0.25)

    /// A dragged card springing back with the finger's speed, slightly past its place.
    public static func springBack(velocity: Double) -> Animation {
        .interpolatingSpring(duration: 0.45, bounce: 0.3, initialVelocity: velocity)
    }

    /// A thrown card leaving at the finger's speed.
    public static func fling(velocity: Double) -> Animation {
        .interpolatingSpring(duration: 0.35, bounce: 0, initialVelocity: velocity)
    }
}

extension Animation {
    /// nil under Reduce Motion, so the change lands at once.
    public func unless(_ reduceMotion: Bool) -> Animation? { reduceMotion ? nil : self }
}
