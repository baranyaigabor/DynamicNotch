import CoreGraphics
import Foundation
import Testing
@testable import DynamicNotch

struct NotchModelTests {
    /// A fresh UserDefaults suite per test, so nothing leaks between runs or into the real domain.
    private func makeDefaults() throws -> UserDefaults {
        let name = "NotchModelTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private let fallback = CGSize(width: 185, height: 32)

    // MARK: Table

    @Test func knownModelUsesTableSize() {
        #expect(NotchModel.size(forModel: "Mac17,8") == CGSize(width: 185, height: 32))   // 16-inch M5 Pro/Max
        #expect(NotchModel.size(forModel: "Mac17,2") == CGSize(width: 185, height: 32))   // 14-inch M5
        #expect(NotchModel.size(forModel: "Mac16,12") == CGSize(width: 179, height: 32))  // 13-inch M4 Air
    }

    @Test func unknownModelHasNoTableSize() {
        #expect(NotchModel.size(forModel: "Mac99,9") == nil)
        #expect(NotchModel.size(forModel: "") == nil)
        // 15-inch Air has no verified width, so the table keeps it nil on purpose.
        #expect(NotchModel.size(forModel: "Mac16,13") == nil)
    }

    @Test func everyIdentifierBelongsToOneChassis() {
        let all = NotchModel.table.flatMap(\.models)
        #expect(Set(all).count == all.count)
    }

    // MARK: Normalisation

    @Test func measurementAtDefaultScalingIsUnchanged() {
        let size = NotchModel.normalized(CGSize(width: 185, height: 32), screenWidth: 1728, model: "Mac17,8")
        #expect(size == CGSize(width: 185, height: 32))
    }

    @Test func measurementAtLargerScalingIsScaledToDefault() {
        // 220 x 38 measured at 2056 pt wide is 185 x 32 at the default 1728 pt.
        let size = NotchModel.normalized(CGSize(width: 220, height: 38), screenWidth: 2056, model: "Mac17,8")
        #expect(size == CGSize(width: 185, height: 32))
    }

    @Test func normalisationNeedsAKnownModel() {
        #expect(NotchModel.normalized(CGSize(width: 220, height: 38), screenWidth: 2056, model: "Mac99,9") == nil)
    }

    // MARK: Priority

    @Test func nothingKnownFallsBackToDefault() throws {
        let defaults = try makeDefaults()
        #expect(NotchModel.resolve(attached: nil, model: "Mac99,9", defaults: defaults) == fallback)
        #expect(NotchModel.resolve(attached: nil, model: nil, defaults: defaults) == fallback)
    }

    @Test func tableIsUsedWhenNothingIsMeasuredOrSaved() throws {
        let defaults = try makeDefaults()
        #expect(NotchModel.resolve(attached: nil, model: "Mac16,12", defaults: defaults) == CGSize(width: 179, height: 32))
    }

    @Test func savedValueForSameModelWinsOverTable() throws {
        let defaults = try makeDefaults()
        NotchModel.save(CGSize(width: 190, height: 33), model: "Mac17,8", defaults: defaults)
        #expect(NotchModel.resolve(attached: nil, model: "Mac17,8", defaults: defaults) == CGSize(width: 190, height: 33))
    }

    @Test func savedValueForDifferentModelIsIgnored() throws {
        let defaults = try makeDefaults()
        NotchModel.save(CGSize(width: 200, height: 30), model: "Mac16,12", defaults: defaults)
        #expect(NotchModel.resolve(attached: nil, model: "Mac17,8", defaults: defaults) == fallback)
    }

    @Test func attachedMeasurementWinsOverSavedAndTable() throws {
        let defaults = try makeDefaults()
        NotchModel.save(CGSize(width: 190, height: 33), model: "Mac17,8", defaults: defaults)
        let attached = (size: CGSize(width: 220, height: 38), screenWidth: CGFloat(2056))
        #expect(NotchModel.resolve(attached: attached, model: "Mac17,8", defaults: defaults) == CGSize(width: 185, height: 32))
    }

    // MARK: Saving

    @Test func rememberStoresNormalisedValueOnce() throws {
        let defaults = try makeDefaults()
        let measured = (size: CGSize(width: 220, height: 38), screenWidth: CGFloat(2056))
        NotchModel.remember(measured, model: "Mac17,8", defaults: defaults)
        #expect(NotchModel.savedSize(model: "Mac17,8", defaults: defaults) == CGSize(width: 185, height: 32))
        #expect(NotchModel.savedSize(model: "Mac16,12", defaults: defaults) == nil)
    }

    @Test func rememberSkipsModelsOutsideTable() throws {
        let defaults = try makeDefaults()
        let measured = (size: CGSize(width: 220, height: 38), screenWidth: CGFloat(2056))
        NotchModel.remember(measured, model: "Mac99,9", defaults: defaults)
        #expect(NotchModel.savedSize(model: "Mac99,9", defaults: defaults) == nil)
    }
}
