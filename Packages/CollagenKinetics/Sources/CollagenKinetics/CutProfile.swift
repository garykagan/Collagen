import Foundation

/// A cut of meat and the conversion that counts as done for it.
///
/// A cut only carries a target. The kinetic parameters are shared, because for a
/// fixed Ea the reference rate and the target trade off exactly.
public struct CutProfile: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    /// Conversion (0…1) at the limiting sensor that counts as done.
    public var target: Double

    public init(id: String = UUID().uuidString, name: String, target: Double) {
        self.id = id
        self.name = name
        self.target = target
    }

    /// 50 % is what a typical smoke reaches under the default constants (in at
    /// ~5 °C, stall around 65–72 °C, pulled at ~94 °C, rested).
    public static let brisket = CutProfile(id: "brisket", name: "Brisket", target: 0.5)

    /// Starting guesses until cooks are rated. The other beef cuts reuse brisket's
    /// target. Pork and lamb are lower because those animals are younger, so their
    /// collagen is less cross-linked and the meat turns tender sooner; by how much
    /// is a guess, not a measurement.
    public static let builtIns: [CutProfile] = [
        brisket,
        CutProfile(id: "beef-chuck", name: "Beef chuck roast", target: 0.5),
        CutProfile(id: "beef-short-ribs", name: "Beef short ribs", target: 0.5),
        CutProfile(id: "pork-shoulder", name: "Pork shoulder", target: 0.4),
        CutProfile(id: "lamb-shoulder", name: "Lamb shoulder", target: 0.4),
    ]

    /// The shipped version of this cut; nil for a custom one.
    public var builtIn: CutProfile? { Self.builtIns.first { $0.id == id } }

    /// Built-in cuts with any saved targets, then the custom cuts. Cuts added in
    /// an app update show up even when an older list was saved.
    public static func merged(saved: [CutProfile]) -> [CutProfile] {
        builtIns.map { cut in
            var cut = cut
            if let match = saved.first(where: { $0.id == cut.id }) { cut.target = match.target }
            return cut
        } + saved.filter { $0.builtIn == nil }
    }
}
