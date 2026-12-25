import Foundation
import Testing
@testable import MiniBoxPresentation

/// The month of another day is another date, in the order of both languages.
struct ProofDateTests {
    private static func marked(_ said: String, _ line: String) -> [String] {
        let proof = VetoProof([line]), found = proof.evidence(for: [said], lines: [1])
        return (found.marks[1] ?? []).map { String(proof[1]!.text[$0]) }
    }

    @Test(arguments: [
        ("Sign the contract by January 5", "The work can start on January 11 at the warehouse."),
        ("Sign the contract by January 5th", "The work can start on January 11 at the warehouse."),
        ("Sign the contract by 5 January", "The work can start on 11 January at the warehouse."),
        ("Sign the contract by the 5 of January", "The work can start on the 11 of January at the warehouse."),
        ("Assine o contrato até 5 de janeiro", "A obra pode começar em 11 de janeiro no galpão."),
    ]) func anotherDayIsAnotherDate(_ said: String, _ line: String) {
        #expect(Self.marked(said, line).isEmpty)
    }

    @Test func theSameDayIsMarked() {
        #expect(Self.marked("Sign the contract by January 5", "The contract must be back on January 5.") == ["contract", "January 5"])
        #expect(Self.marked("Sign the contract by 5 January", "The contract must be back on 5 January.") == ["contract", "5 January"])
        // As in Portuguese: a month without its day does not mark a date with one. A year is not a day.
        #expect(Self.marked("The team is free in January", "The team is free again on January 11.").contains { $0.contains("January") } == false)
        #expect(Self.marked("The new budget starts in January", "The budget of January 2026 is approved.").contains { $0.contains("January") })
    }
}
