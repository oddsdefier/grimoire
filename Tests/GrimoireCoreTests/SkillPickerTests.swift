import Foundation
import Testing
@testable import GrimoireCore

struct SkillPickerTests {
    @Test func firstDownSelectsTheFirstMatchAndCopyFollowsSelection() {
        let markdown = "---\nname: design-review\n---\n\n# Review **this**\n"
        let skills = [
            Skill(id: "accessibility", markdown: "First at launch"),
            Skill(id: "api-design", markdown: "API"),
            Skill(id: "design-review", markdown: markdown)
        ]
        var picker = SkillPicker()
        picker.query = "  DESIGN "
        let matches = picker.results(in: .remote(skills))
        #expect(picker.preview(in: matches)?.id == "api-design")
        #expect(picker.selectedID == nil)
        picker.selectFirst(in: matches)
        #expect(picker.selectedID == "api-design")
        picker.move(.down, in: matches)
        #expect(picker.preview(in: matches)?.markdown == markdown)
        picker.move(.down, in: matches)
        #expect(picker.selectedID == "design-review")
        picker.move(.up, in: matches)
        #expect(picker.selectedID == "api-design")
        picker.move(.up, in: matches)
        #expect(picker.selectedID == "api-design")
    }

    @Test func filtersResetSelectionAndEmptyResultsHaveNothingToCopy() {
        var draft = LocalSkill()
        draft.name = "Draft notes"
        var ready = LocalSkill()
        ready.name = "Review"
        ready.stage = .ready
        ready.markdown = "# Ready"
        let library = SkillPicker.Library.local([draft, ready])
        var picker = SkillPicker()
        picker.selectFirst(in: picker.results(in: library))
        picker.stage = .ready
        #expect(picker.selectedID == nil)
        let matches = picker.results(in: library)
        #expect(matches.map(\.title) == ["Review"])
        picker.selectFirst(in: matches)
        #expect(picker.preview(in: matches)?.markdown == "# Ready")
        picker.query = "notes"
        #expect(picker.selectedID == nil)
        let empty = picker.results(in: library)
        picker.selectFirst(in: empty)
        picker.move(.down, in: empty)
        #expect(picker.preview(in: empty) == nil)
    }

    @Test func committingTheSameSearchKeepsTheSelectedSkill() {
        var picker = SkillPicker()
        picker.query = "design"
        let matches = picker.results(in: .remote([Skill(id: "design", markdown: "Instructions")]))
        picker.selectFirst(in: matches)
        picker.query = "design"
        #expect(picker.selectedID == "design")
    }

    @Test func searchFindsDescriptionsAfterNameMatches() {
        func skill(_ id: String, _ description: String, body: String = "") -> Skill {
            Skill(id: id, markdown: "---\nname: \(id)\ndescription: \(description)\n---\n\(body)")
        }
        let skills = [
            skill("animations", "\"Choose an Easing curve\""),
            skill("colors", "Pick a palette", body: "Not about easing"),
            skill("easing-review", "Check easing"),
            skill("motion", ">-\n  Fix slow\n  easing")
        ]
        var picker = SkillPicker()
        picker.query = " easing "
        #expect(picker.results(in: .remote(skills)).map(\.id) == ["easing-review", "animations", "motion"])
        picker.query = "slow easing"
        #expect(picker.results(in: .remote(skills)).map(\.id) == ["motion"])
        picker.query = ""
        #expect(picker.results(in: .remote(skills)).map(\.id) == skills.map(\.id))
    }

    @Test func localDescriptionSearchKeepsTheStageFilter() {
        var draft = LocalSkill()
        draft.name = "Draft notes"
        draft.markdown = "---\ndescription: Plan a launch\n---\n"
        var ready = draft
        ready.id = UUID()
        ready.name = "Release"
        ready.stage = .ready
        var picker = SkillPicker()
        picker.query = "launch"
        #expect(picker.results(in: .local([draft, ready])).map(\.title) == ["Draft notes", "Release"])
        picker.stage = .ready
        #expect(picker.results(in: .local([draft, ready])).map(\.title) == ["Release"])
    }

    @Test func searchReadsTheNewDescriptionAfterAnEdit() {
        var picker = SkillPicker()
        picker.query = "easing"
        let old = Skill(id: "motion", markdown: "---\ndescription: Pick easing\n---\n")
        let new = Skill(id: "motion", markdown: "---\ndescription: Pick a color\n---\n")
        #expect(picker.results(in: .remote([old])).count == 1)
        #expect(picker.results(in: .remote([new])).isEmpty)
    }
}
