import Foundation

let source = DialProfile(application: nil, name: "Editing", overrides: [
    .topLeft: .macro("editing-macro"),
    .upperLeft: .switchProfile(.profile("missing-profile")),
    .lowerLeft: .macro("missing-macro"),
], identifier: "editing-profile")
let dependency = DialProfile(application: nil, name: "Review", overrides: [
    .topRight: .macro("review-macro"),
], identifier: "review-profile")
let unrelated = DialProfile(application: nil, name: "Unrelated", identifier: "unrelated-profile")

let editingMacro = DialMacro(id: "editing-macro", name: "Start Review", groups: [[
    MacroStep(action: .switchProfile(.profile(dependency.id))),
    MacroStep(action: .mouse(.left, modifiers: [.option, .shift])),
    MacroStep(action: .modifierHold(.command)),
]])
let reviewMacro = DialMacro(id: "review-macro", name: "Back to Edit", groups: [[
    MacroStep(action: .switchProfile(.profile(source.id))),
]])
let unrelatedMacro = DialMacro(id: "unrelated-macro", name: "Unrelated")
let settings = DialMappings(
    fallback: [
        .clockwise: .smoothScroll(.right, pixels: 40, modifiers: .control),
        .topMiddle: .macro("missing-fallback-macro")
    ],
    profiles: [source, dependency, unrelated],
    fallbackOptions: [.clockwise: MappingOptions(note: "Timeline scroll")],
    macros: [editingMacro, reviewMacro, unrelatedMacro]
)

let localProfile = DialProfile(application: nil, name: "Local Editing", overrides: [
    .topLeft: .macro("editing-macro"),
], identifier: source.id)
let localMacro = DialMacro(id: editingMacro.id, name: "Local Macro")
let current = DialMappings(fallback: [.topLeft: .macro(reviewMacro.id), .clockwise: .scroll(.down, lines: 3)],
                           profiles: [localProfile], macros: [localMacro])

// A backup only needs the fields present in the initial Dial OSS mappings model.
let initialArchive = Data("""
    {"version":1,"scope":{"allSettings":{}},"mappings":{"fallback":[],"profiles":[
      {"application":{"id":"com.apple.Safari","name":"Safari","path":"/Applications/Safari.app"},"name":"Safari","overrides":[]}
    ]}}
    """.utf8)
