import Foundation
import Testing

@testable import BuddyCore

@Test func routineBoundaries() throws {
    let defaults = Routine.templates
    #expect(Routine.validSet(defaults))
    #expect(!Routine.validSet(defaults + [defaults[0]]))
    #expect(try JSONDecoder().decode([Routine].self, from: JSONEncoder().encode(defaults)) == defaults)
    var r = Routine(title: "出门", steps: [.guardDesk, .wake])
    #expect(r.problem != nil)
    r.steps = [.guardDesk]
    r.phone = true
    #expect(r.problem != nil)
    r.steps = [.lower, .petHere, .greet]
    #expect(r.problem == nil)
    r.onMatch = true
    #expect(r.problem == nil)
    r.steps = [.watch]
    #expect(!r.validForPhone && !r.validForMatch)
    r.steps = [.clipboardResume]
    #expect(r.problem != nil)
    r.steps = Array(repeating: .greet, count: 13)
    #expect(r.problem != nil)
    #expect(RoutineAction(rawValue: "shell") == nil)
}
