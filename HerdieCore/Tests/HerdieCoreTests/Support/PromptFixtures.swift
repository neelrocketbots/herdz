import Foundation
@testable import HerdieCore

/// A spike screen, parsed: `prompt-<name>.txt` in Fixtures (`prompt-v339-*` are claude 2.1.339 screens, plan 5 spike).
func promptScreen(_ name: String) throws -> PromptScreen {
    PromptScreen.parse(try Fixture.text("prompt-\(name).txt"))
}

func promptCall(_ name: String, _ input: String, id: String = "toolu_1") throws -> ToolCall {
    ToolCall(id: id, name: name, input: try JSONValue(parsing: input), result: nil)
}

enum PromptJSON {
    static let colour = #"{"questions":[{"question":"Which colour?","header":"Colour","multiSelect":false,"options":[{"label":"Red","description":"A warm, bold colour."},{"label":"Green","description":"A calm, natural colour."},{"label":"Blue","description":"A cool, steady colour."}]}]}"#
    static let threeQuestions = #"{"questions":[{"question":"Which colour?","header":"Colour","multiSelect":false,"options":[{"label":"Red","description":"A warm, bold colour."},{"label":"Green","description":"A calm, natural colour."},{"label":"Blue","description":"A cool, steady colour."}]},{"question":"Which size?","header":"Size","multiSelect":false,"options":[{"label":"Small","description":"The smaller size."},{"label":"Large","description":"The larger size."}]},{"question":"Which fruit?","header":"Fruit","multiSelect":false,"options":[{"label":"Apple","description":"A crisp, sweet fruit."},{"label":"Pear","description":"A soft, juicy fruit."}]}]}"#
    static let toppings = #"{"questions":[{"question":"Which toppings?","header":"Toppings","multiSelect":true,"options":[{"label":"Cheese","description":"Melted and stretchy."},{"label":"Ham","description":"Savoury sliced meat."},{"label":"Olives","description":"Salty and briny."},{"label":"Onion","description":"Sharp and sweet when cooked."}]}]}"#
    static let plan = ##"{"plan":"# Plan: create plan-out.txt\n\n## Steps\n1. Write `plan-out.txt` with the content `hi`.\n","planFilePath":"/Users/me/.claude/plans/snug-leaping-micali.md"}"##
}
