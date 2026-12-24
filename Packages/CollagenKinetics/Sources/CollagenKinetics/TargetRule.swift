/// When a cook counts as done: as soon as its conversion, in the whole percents
/// people see, is the target. The half percent before it means nothing for the
/// meat, and "50 %, below the target of 50 %" looks wrong.
public enum TargetRule {
    /// The least conversion that is shown as the target.
    public static func doneConversion(for target: Double) -> Double {
        ((target * 100).rounded() - 0.5) / 100
    }

    public static func isReached(_ conversion: Double, target: Double) -> Bool {
        conversion >= doneConversion(for: target)
    }
}
