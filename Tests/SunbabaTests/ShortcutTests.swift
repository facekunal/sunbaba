import Carbon.HIToolbox
import Foundation
import Testing
@testable import Sunbaba

struct ShortcutRuleTests {
    @Test func fnAloneIsAllowed() {
        #expect(Shortcut.fn.isAllowed)
    }

    @Test(arguments: [kVK_RightCommand, kVK_RightOption, kVK_RightControl, kVK_RightShift])
    func singleRightHandModifierIsAllowed(keyCode: Int) {
        #expect(Shortcut(keyCode: UInt16(keyCode), modifiers: 0, displayName: "x").isAllowed)
    }

    @Test(arguments: [kVK_Command, kVK_Option, kVK_Control, kVK_Shift])
    func singleLeftHandModifierIsRejected(keyCode: Int) {
        #expect(!Shortcut(keyCode: UInt16(keyCode), modifiers: 0, displayName: "x").isAllowed)
    }

    @Test func plainKeyIsRejected() {
        #expect(!Shortcut(keyCode: UInt16(kVK_ANSI_A), modifiers: 0, displayName: "A").isAllowed)
    }

    @Test(arguments: [cmdKey, controlKey, controlKey | optionKey, cmdKey | shiftKey])
    func combinationWithCommandOrControlIsAllowed(modifiers: Int) {
        #expect(Shortcut(keyCode: UInt16(kVK_Space), modifiers: UInt32(modifiers), displayName: "x").isAllowed)
    }

    @Test(arguments: [optionKey, shiftKey, optionKey | shiftKey])
    func combinationWithoutCommandOrControlIsRejected(modifiers: Int) {
        #expect(!Shortcut(keyCode: UInt16(kVK_ANSI_A), modifiers: UInt32(modifiers), displayName: "x").isAllowed)
    }

    @Test func combinationWhoseKeyIsItselfAModifierIsRejected() {
        #expect(!Shortcut(keyCode: UInt16(kVK_RightShift), modifiers: UInt32(cmdKey), displayName: "x").isAllowed)
    }
}

struct ShortcutStoreTests {
    /// A store on its own empty preferences, removed afterwards.
    private func withStore(_ body: (ShortcutStore, UserDefaults) throws -> Void) throws {
        let name = "SunbabaTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(ShortcutStore(defaults: defaults), defaults)
    }

    @Test func nothingSavedLoadsFn() throws {
        try withStore { store, _ in
            #expect(store.load() == .fn)
        }
    }

    @Test(arguments: [Shortcut.fn, .controlOptionSpace])
    func savedShortcutLoadsBack(shortcut: Shortcut) throws {
        try withStore { store, _ in
            store.save(shortcut)
            #expect(store.load() == shortcut)
        }
    }

    @Test func rightModifierWrittenByHandGetsItsName() throws {
        try withStore { store, defaults in
            defaults.set(["keyCode": kVK_RightCommand, "modifiers": 0], forKey: ShortcutStore.key)
            #expect(store.load().displayName == "Right ⌘")
        }
    }

    @Test func rejectedShortcutLoadsFn() throws {
        try withStore { store, defaults in
            defaults.set(["keyCode": kVK_ANSI_A, "modifiers": 0, "name": "A"], forKey: ShortcutStore.key)
            #expect(store.load() == .fn)
        }
    }

    @Test(arguments: [-1, 1 << 40])
    func outOfRangeNumbersLoadFn(value: Int) throws {
        try withStore { store, defaults in
            defaults.set(["keyCode": value, "modifiers": value], forKey: ShortcutStore.key)
            #expect(store.load() == .fn)
        }
    }

    @Test func unreadableValueLoadsFn() throws {
        try withStore { store, defaults in
            defaults.set("nonsense", forKey: ShortcutStore.key)
            #expect(store.load() == .fn)
        }
    }
}

struct ShortcutPlanTests {
    @Test func fnIsUsedWithAccessibility() {
        let plan = ShortcutPlan(configured: .fn, accessibilityTrusted: true)
        #expect(plan.active == .fn)
        #expect(plan.hint == "Hold fn to talk")
    }

    @Test func fnFallsBackWithoutAccessibilityAndSaysWhy() {
        let plan = ShortcutPlan(configured: .fn, accessibilityTrusted: false)
        #expect(plan.active == .controlOptionSpace)
        #expect(plan.hint == "Hold ⌃⌥Space to talk (fn needs Accessibility)")
    }

    @Test func combinationNeedsNoAccessibility() {
        let plan = ShortcutPlan(configured: .controlOptionSpace, accessibilityTrusted: false)
        #expect(plan.active == .controlOptionSpace)
        #expect(plan.hint == "Hold ⌃⌥Space to talk")
    }
}
