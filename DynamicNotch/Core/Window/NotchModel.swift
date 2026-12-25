import AppKit

/// Notch size for displays whose notch cannot be measured right now, plus the last measurement.
///
/// Units: every size here is in points at the built-in panel's DEFAULT scaled resolution (the one
/// macOS selects out of the box, `Chassis.defaultWidth`). A measurement taken while the user runs
/// another scaling is converted by `normalized(_:screenWidth:model:)` before it is saved or used,
/// so the stored value does not depend on which scaling was active. The notch is a fixed physical
/// object, so its point size scales with the screen's width in points.
enum NotchModel {
    /// One chassis family. Identifiers that share a notch share one entry.
    struct Chassis: Sendable {
        /// `hw.model` identifiers, from Apple's "Identify your MacBook Pro/Air model" pages.
        let models: [String]
        /// Notch in points at `defaultWidth`. nil = no verified width, so the default size is used.
        let size: CGSize?
        /// Default scaled width of the built-in panel, in points.
        let defaultWidth: CGFloat
    }

    static let table: [Chassis] = [
        // MacBook Pro 14-inch, M1 Pro (2021) through the M5 generation.
        // Size 185 x 32 at 1512 x 982 (default).
        //   Width, measured: on Mac17,2 at 1512 pt the left auxiliary area ends at 665 and the right starts
        //   at 850 (github.com/toshrun/notched issue 113). NotchBay (notchbay.com/blog/macbook-notch-size)
        //   also reports 185 x 32 measured with NSScreen.
        //   Height: safeAreaInsets.top = 32 (github.com/TheBoredTeam/boring.notch PR 1791).
        //   Default 1512 x 982: Apple Wiki (theapplewiki.com, MacBook Pro 14-inch 2021) and NotchBay.
        //   Assumption: the 2021-2024 identifiers share the notch; only the M5 base was read directly.
        //   Mac17,11 and Mac17,13 (PROLED) are listed by Apple; same size assumed, not verified.
        Chassis(
            models: ["MacBookPro18,3", "MacBookPro18,4",
                     "Mac14,5", "Mac14,9",
                     "Mac15,3", "Mac15,6", "Mac15,8", "Mac15,10",
                     "Mac16,1", "Mac16,6", "Mac16,8",
                     "Mac17,2", "Mac17,7", "Mac17,9", "Mac17,11", "Mac17,13"],
            size: CGSize(width: 185, height: 32),
            defaultWidth: 1512),

        // MacBook Pro 16-inch, M1 Pro (2021) through the M5 generation.
        // Size 185 x 32 at 1728 x 1117 (default).
        //   Derived by calculation: crestnotch.app/macbook-notch-dimensions measures 220 pt wide at a 2056 pt
        //   scaling (2056 - 918 - 918 = 220). 220 x 1728 / 2056 = 184.9, rounded to 185. Height 38 x 1728 / 2056
        //   = 31.9, rounded to 32. The same 370 x 64 px panel notch as the 14-inch (370 / 2 = 185 at 2x).
        //   Persona PR 16312 also gives 771.5 to 956.5 = 185 pt.
        //   Default 1728 x 1117: crestnotch.app, read as the default. NotchBay labels 1800 x 1169 as the default,
        //   which conflicts (1800 is a "More Space" option on the 14-inch too).
        //   Assumption: as for the 14-inch, the 2021-2024 identifiers share the notch.
        Chassis(
            models: ["MacBookPro18,1", "MacBookPro18,2",
                     "Mac14,6", "Mac14,10",
                     "Mac15,7", "Mac15,9", "Mac15,11",
                     "Mac16,5", "Mac16,7",
                     "Mac17,6", "Mac17,8", "Mac17,10", "Mac17,12"],
            size: CGSize(width: 185, height: 32),
            defaultWidth: 1728),

        // MacBook Air 13-inch, M2 (2022) through M5.
        // Size 179 x 32 at 1470 x 956 (default).
        //   Width: github.com/Kappaemme-git/limit-notch reports a 179 x 32 pt notch on a 13-inch Air. It reads
        //   the auxiliary areas at runtime, but the README does not name the hardware. Single source, not verified.
        //   Height 32: boring.notch PR 1791 (measured on a 13-inch M2 Air); NotchBay "reported".
        //   Default 1470 x 956: NotchBay and a Hacker News comment.
        //   Mac14,2 is the 13-inch M2 by elimination (Apple lists Mac14,15 as the 15-inch M2).
        Chassis(
            models: ["Mac14,2", "Mac15,12", "Mac16,12", "Mac17,3"],
            size: CGSize(width: 179, height: 32),
            defaultWidth: 1470),

        // MacBook Air 15-inch, M2 (2023) through M5.
        // Size not verified: no width source found. The notch-fight PR 1 reports 209 x 38, but it labels the
        // machine Mac14,2 (13-inch) at 1710 x 1112, which is inconsistent, so it is not used. NotchBay gives
        // about 32 pt height, "reported", with no width.
        // Default width 1710: Apple Wiki (1710 x 1107), 1440px.com and NotchBay (1710 x 1112). Width agrees.
        // Until a measurement exists, a 15-inch Air uses the built-in measurement or the saved value, else the default.
        Chassis(
            models: ["Mac14,15", "Mac15,13", "Mac16,13", "Mac17,4"],
            size: nil,
            defaultWidth: 1710),
    ]

    /// Used when nothing is measured, saved, or in the table.
    static let defaultSize = CGSize(width: 185, height: 32)

    private static let modelKey = "notchModel.hwModel"
    private static let widthKey = "notchModel.width"
    private static let heightKey = "notchModel.height"

    /// `hw.model` of this Mac, read once through sysctl. nil if the call fails.
    static let currentModel: String? = {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }()

    static func chassis(forModel model: String) -> Chassis? {
        table.first { $0.models.contains(model) }
    }

    /// Table size in default points for a `hw.model`, or nil if the model is unknown or unverified.
    static func size(forModel model: String) -> CGSize? {
        chassis(forModel: model)?.size
    }

    /// Converts a notch measured on a screen `screenWidth` points wide to the model's default scaling.
    /// Returns nil for models outside the table, since their default width is unknown.
    static func normalized(_ measured: CGSize, screenWidth: CGFloat, model: String) -> CGSize? {
        guard let entry = chassis(forModel: model), screenWidth > 0, measured.width > 0, measured.height > 0 else {
            return nil
        }
        let factor = entry.defaultWidth / screenWidth
        return CGSize(width: halfPoints(measured.width * factor), height: halfPoints(measured.height * factor))
    }

    /// Notch of a screen that has one. Only a built-in panel reports a safe-area inset.
    @MainActor
    static func measure(_ screen: NSScreen) -> (size: CGSize, screenWidth: CGFloat)? {
        let height = screen.safeAreaInsets.top
        guard height > 0,
              let left = screen.auxiliaryTopLeftArea?.width,
              let right = screen.auxiliaryTopRightArea?.width,
              left > 0, right > 0,
              screen.frame.width - left - right > 0 else { return nil }
        return (CGSize(width: screen.frame.width - left - right, height: height), screen.frame.width)
    }

    /// The first attached screen with a measurable notch, if any.
    @MainActor
    static func attachedNotch() -> (size: CGSize, screenWidth: CGFloat)? {
        NSScreen.screens.lazy.compactMap(measure).first
    }

    /// Size for a display without a measurable notch, in priority order:
    /// (a) notch measured on an attached built-in screen, normalised;
    /// (b) last measurement saved for this same model;
    /// (c) the table entry for this model;
    /// (d) `defaultSize`.
    static func resolve(attached: (size: CGSize, screenWidth: CGFloat)?, model: String?, defaults: UserDefaults) -> CGSize {
        if let attached, let model, let size = normalized(attached.size, screenWidth: attached.screenWidth, model: model) {
            return size
        }
        if let saved = savedSize(model: model, defaults: defaults) { return saved }
        if let model, let size = size(forModel: model) { return size }
        return defaultSize
    }

    /// The saved measurement, only if it was taken on `model`. A different model's value is ignored.
    static func savedSize(model: String?, defaults: UserDefaults) -> CGSize? {
        guard let model, defaults.string(forKey: modelKey) == model else { return nil }
        let width = defaults.double(forKey: widthKey), height = defaults.double(forKey: heightKey)
        guard width > 0, height > 0 else { return nil }
        return CGSize(width: CGFloat(width), height: CGFloat(height))
    }

    /// Stores a size already normalised to the default scaling (see `normalized`).
    static func save(_ size: CGSize, model: String, defaults: UserDefaults) {
        defaults.set(model, forKey: modelKey)
        defaults.set(Double(size.width), forKey: widthKey)
        defaults.set(Double(size.height), forKey: heightKey)
    }

    /// Normalises a built-in measurement and saves it. Skips models outside the table and unchanged values.
    static func remember(_ measured: (size: CGSize, screenWidth: CGFloat), model: String?, defaults: UserDefaults) {
        guard let model, let size = normalized(measured.size, screenWidth: measured.screenWidth, model: model),
              savedSize(model: model, defaults: defaults) != size else { return }
        save(size, model: model, defaults: defaults)
    }

    /// Rounds to half a point, so stored values stay stable between runs.
    private static func halfPoints(_ value: CGFloat) -> CGFloat {
        (value * 2).rounded() / 2
    }
}
