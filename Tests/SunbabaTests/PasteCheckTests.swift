import Testing
@testable import Sunbaba

struct PasteCheckTests {
    private let mail = PasteTarget(processID: 1, name: "Mail")
    private let slack = PasteTarget(processID: 2, name: "Slack")

    @Test func textRolesAndSettableValuesAreEditable() {
        #expect(FocusedField.classify(role: "AXTextArea", isValueSettable: false, bundleID: nil) == .editable)
        #expect(FocusedField.classify(role: "AXGroup", isValueSettable: true, bundleID: nil) == .editable)
        #expect(FocusedField.classify(role: "AXTextField", isValueSettable: true, bundleID: "com.apple.finder") == .editable)
    }

    @Test func controlsAreNotEditableEvenWithASettableValue() {
        #expect(FocusedField.classify(role: "AXSlider", isValueSettable: true, bundleID: nil) == .notEditable)
        #expect(FocusedField.classify(role: "AXButton", isValueSettable: false, bundleID: nil) == .notEditable)
    }

    @Test func finderWithoutATextFieldIsNotEditable() {
        #expect(FocusedField.classify(role: "AXGroup", isValueSettable: false, bundleID: "com.apple.finder") == .notEditable)
    }

    @Test(arguments: ["AXGroup", "AXWebArea", "AXWindow", "AXImage", "AXTable"])
    func otherRolesAreUnknown(role: String) {
        #expect(FocusedField.classify(role: role, isValueSettable: false, bundleID: "com.microsoft.VSCode") == .unknown)
    }

    @Test func noElementIsUnknown() {
        #expect(FocusedField.classify(role: nil, isValueSettable: false, bundleID: "com.apple.finder") == .unknown)
    }

    @Test func aChangedAppHolds() {
        let reason = PasteHold.reason(target: mail, front: slack) { .editable }
        #expect(reason == .appChanged(from: "Mail", to: "Slack"))
        #expect(reason?.title == "Not pasted: you switched from Mail to Slack")
    }

    @Test func onlyAClearlyMissingFieldHolds() {
        #expect(PasteHold.reason(target: mail, front: mail) { .notEditable } == .noTextField)
        #expect(PasteHold.reason(target: mail, front: mail) { .unknown } == nil)
        #expect(PasteHold.reason(target: nil, front: slack) { .editable } == nil)
    }
}
