import Foundation
import Testing
@testable import GrimoireCore

struct SkillPickerTests {
    @Test func firstDownLeavesThePreviewedMatchAndCopyFollowsSelection() {
        let markdown = "---\nname: design-review\n---\n\n# Review **this**\n"
        let skills = [
            Skill(id: "accessibility", markdown: "First at launch"),
            Skill(id: "design-api", markdown: "API"),
            Skill(id: "design-review", markdown: markdown)
        ]
        var picker = SkillPicker()
        picker.query = "  DESIGN "
        let matches = picker.results(in: .remote(skills))
        #expect(picker.preview(in: matches)?.id == "design-api")
        #expect(picker.selectedID == nil)
        // The preview already shows the first match, so the first press must go past it.
        picker.move(.down, in: matches)
        #expect(picker.preview(in: matches)?.markdown == markdown)
        picker.move(.down, in: matches)
        #expect(picker.selectedID == "design-review")
        picker.move(.up, in: matches)
        #expect(picker.selectedID == "design-api")
        picker.move(.up, in: matches)
        #expect(picker.selectedID == "design-api")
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

    @Test func searchMatchesEachWordInAnyOrder() {
        let skills = [
            Skill(id: "emil-ui-polish", markdown: "---\ndescription: Finish a screen\n---\n"),
            Skill(id: "emil-ui-review", markdown: "---\ndescription: Judge the polish\n---\n"),
            Skill(id: "polish", markdown: "")
        ]
        var picker = SkillPicker()
        func found(_ query: String) -> [String] {
            picker.query = query
            return picker.results(in: .remote(skills)).map(\.id)
        }
        #expect(found("emil polish") == ["emil-ui-polish", "emil-ui-review"])
        #expect(found("polish  emil") == ["emil-ui-polish", "emil-ui-review"])
        #expect(found("ui-pol") == ["emil-ui-polish"])
        #expect(found("polish missing").isEmpty)
    }

    @Test func namesThatStartWithTheSearchComeFirst() {
        let library = SkillPicker.Library.remote(["build-ui", "my-ui-review", "UI-Review", "ui-kit"].map {
            Skill(id: $0, markdown: "")
        })
        var picker = SkillPicker()
        picker.query = "ui"
        #expect(picker.results(in: library).map(\.id) == ["UI-Review", "ui-kit", "build-ui", "my-ui-review"])
        #expect(picker.results(in: library, pins: ["my-ui-review", "ui-kit"]).map(\.id)
                == ["ui-kit", "UI-Review", "my-ui-review", "build-ui"])
        picker.query = "ui rev"
        #expect(picker.results(in: library).map(\.id) == ["UI-Review", "my-ui-review"])
    }

    @Test func oneResultStaysSelected() {
        var picker = SkillPicker()
        let results = picker.results(in: .remote([Skill(id: "only", markdown: "")]))
        picker.move(.down, in: results)
        #expect(picker.selectedID == "only")
    }

    @Test func selectsTheFirstAndLastResult() {
        var picker = SkillPicker()
        let results = picker.results(in: .remote(["a", "b", "c"].map { Skill(id: $0, markdown: "") }))
        picker.selectLast(in: results)
        #expect(picker.selectedID == "c")
        picker.selectFirst(in: results)
        #expect(picker.selectedID == "a")
        picker.selectLast(in: [])
        #expect(picker.selectedID == nil)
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

    @Test func pinnedSkillsLeadTheListAndEachSearchGroup() {
        func skill(_ id: String, _ description: String = "") -> Skill {
            Skill(id: id, markdown: "---\ndescription: \(description)\n---\n")
        }
        let library = SkillPicker.Library.remote([
            skill("colors", "easing"), skill("easing-a"), skill("easing-b"), skill("motion", "easing"), skill("other")
        ])
        let pins: Set = ["motion", "easing-b", "missing"]
        var picker = SkillPicker()
        picker.selectedID = "motion"
        let all = picker.results(in: library, pins: pins)
        #expect(all.map(\.id) == ["easing-b", "motion", "colors", "easing-a", "other"])
        #expect(all.map(\.isPinned) == [true, true, false, false, false])
        #expect(picker.preview(in: all)?.id == "motion")
        picker.query = "easing"
        #expect(picker.results(in: library, pins: pins).map(\.id) == ["easing-b", "easing-a", "motion", "colors"])
    }

    @Test func localPinsKeepTheStageFilter() {
        var draft = LocalSkill()
        draft.name = "Draft"
        var ready = LocalSkill()
        ready.name = "Ready"
        ready.stage = .ready
        let library = SkillPicker.Library.local([draft, ready])
        let pins: Set = [ready.id.uuidString]
        var picker = SkillPicker()
        #expect(picker.results(in: library, pins: pins).map(\.title) == ["Ready", "Draft"])
        picker.stage = .draft
        #expect(picker.results(in: library, pins: pins).map(\.title) == ["Draft"])
    }
}
