import BuddyCore
import Foundation
import Testing

@Test func groupedCompletionExactlyOnce() {
    let watch = WaitGroup.Key.watch(UUID())
    var all = WaitGroup([.job("a"), .download, watch], goal: .all, stopOnFailure: true)!
    let change7 = !all.update(.job("b"), success: true)
    #expect(change7)
    let change8 = all.update(.download, success: true)
    #expect(change8)
    let change9 = !all.update(.download, success: false)
    #expect(change9)
    let change10 = all.update(.job("a"), success: true)
    #expect(change10)
    #expect(all.pending == [watch] && all.outcome == nil)
    let change12 = all.update(watch, success: true)
    #expect(change12)
    all.expire()
    #expect(all.succeeded == 3 && all.outcome == .done)
    let change15 = !all.update(watch, success: true)
    #expect(change15)
    #expect(WaitGroup([.download, .download], goal: .any, stopOnFailure: false) == nil)
    #expect(WaitGroup([], goal: .any, stopOnFailure: false) == nil)
    #expect(WaitGroup((0..<9).map { .job(String($0)) }, goal: .any, stopOnFailure: false) == nil)
}
@Test func groupedFailureAndExpiry() {
    var any = WaitGroup([.job("a"), .download], goal: .any, stopOnFailure: false)!
    var timeout = any
    var cancelled = any
    var fail = WaitGroup(any.keys, goal: .all, stopOnFailure: true)!
    timeout.expire()
    let change26 = timeout.outcome == .timedOut && !timeout.update(.job("a"), success: true)
    #expect(change26)
    cancelled.cancel()
    #expect(cancelled.outcome == .cancelled && !cancelled.observes(.download))
    any.update(.job("a"), success: false)
    #expect(any.outcome == nil)
    any.update(.download, success: true)
    #expect(any.outcome == .done)
    fail.update(.job("a"), success: false)
    #expect(fail.outcome == .incomplete && !fail.observes(.download))
}
