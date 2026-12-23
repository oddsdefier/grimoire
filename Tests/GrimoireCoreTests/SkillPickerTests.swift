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
        let matches = picker.results(in: .spells(skills))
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

    @Test func committingTheSameSearchKeepsTheSelectedSkill() {
        var picker = SkillPicker()
        picker.query = "design"
        let matches = picker.results(in: .spells([Skill(id: "design", markdown: "Instructions")]))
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
        #expect(picker.results(in: .spells(skills)).map(\.id) == ["easing-review", "animations", "motion"])
        picker.query = "slow easing"
        #expect(picker.results(in: .spells(skills)).map(\.id) == ["motion"])
        picker.query = ""
        #expect(picker.results(in: .spells(skills)).map(\.id) == skills.map(\.id))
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
            return picker.results(in: .spells(skills)).map(\.id)
        }
        #expect(found("emil polish") == ["emil-ui-polish", "emil-ui-review"])
        #expect(found("polish  emil") == ["emil-ui-polish", "emil-ui-review"])
        #expect(found("ui-pol") == ["emil-ui-polish"])
        #expect(found("polish missing").isEmpty)
    }

    @Test func namesThatStartWithTheSearchComeFirst() {
        let library = SkillPicker.Library.spells(["build-ui", "my-ui-review", "UI-Review", "ui-kit"].map {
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
        let results = picker.results(in: .spells([Skill(id: "only", markdown: "")]))
        picker.move(.down, in: results)
        #expect(picker.selectedID == "only")
    }

    @Test func selectsTheFirstAndLastResult() {
        var picker = SkillPicker()
        let results = picker.results(in: .spells(["a", "b", "c"].map { Skill(id: $0, markdown: "") }))
        picker.selectLast(in: results)
        #expect(picker.selectedID == "c")
        picker.selectFirst(in: results)
        #expect(picker.selectedID == "a")
        picker.selectLast(in: [])
        #expect(picker.selectedID == nil)
    }

    @Test func searchReadsTheNewDescriptionAfterAnEdit() {
        var picker = SkillPicker()
        picker.query = "easing"
        let old = Skill(id: "motion", markdown: "---\ndescription: Pick easing\n---\n")
        let new = Skill(id: "motion", markdown: "---\ndescription: Pick a color\n---\n")
        #expect(picker.results(in: .spells([old])).count == 1)
        #expect(picker.results(in: .spells([new])).isEmpty)
    }

    @Test func pinnedSkillsLeadTheListAndEachSearchGroup() {
        func skill(_ id: String, _ description: String = "") -> Skill {
            Skill(id: id, markdown: "---\ndescription: \(description)\n---\n")
        }
        let library = SkillPicker.Library.spells([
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

    @Test func newSearchResetsTheSelectionAndNoResultHasNothingToCopy() {
        let library = SkillPicker.Library.spells([Skill(id: "review", markdown: "")])
        var picker = SkillPicker()
        picker.selectFirst(in: picker.results(in: library))
        picker.query = "notes"
        #expect(picker.selectedID == nil)
        let empty = picker.results(in: library)
        picker.selectFirst(in: empty)
        picker.move(.down, in: empty)
        #expect(picker.preview(in: empty) == nil)
    }

    @Test func ideaSearchReadsTheFullTextAndKeepsTheOrder() {
        let library = SkillPicker.Library.ideas([
            Idea(id: "3", text: "Release notes\nfrom git log"),
            Idea(id: "2", text: "Logo check"),
            Idea(id: "1", text: "# Git\nWrite a log")
        ])
        var picker = SkillPicker()
        #expect(picker.results(in: library).map(\.title) == ["Release notes", "Logo check", "Git"])
        picker.query = "LOG git"
        #expect(picker.results(in: library).map(\.id) == ["3", "1"])
    }

    @Test func anEditNeverRemovesTheSelectedIdeaFromTheSearch() {
        var picker = SkillPicker()
        picker.query = "git"
        picker.selectedID = "1"
        let library = SkillPicker.Library.ideas([Idea(id: "2", text: "Other"), Idea(id: "1", text: "Renamed")])
        #expect(picker.results(in: library).map(\.id) == ["1"])
        picker.query = "gi"
        #expect(picker.results(in: library).isEmpty)
    }
}
