import BuddyCore
import Foundation
import Testing

@Test func invitationAndPairingRequired() throws {
    let secret = VisitInvite.make()
    #expect(VisitInvite.normalize(secret)?.count == 24)
    #expect(VisitInvite.normalize("ABCD") == nil)
    #expect(VisitInvite.normalize(String(repeating: "0", count: 24)) == nil)
    var a = VisitConversation()
    var b = VisitConversation()
    let tooEarly = a.packet(.coffee)
    #expect(tooEarly == nil)
    func send(_ action: VisitAction, guest: Bool = false) -> Bool {
        if guest {
            guard let d = b.packet(action) else { return false }
            return a.receive(d) == action
        }
        guard let d = a.packet(action) else { return false }
        return b.receive(d) == action
    }
    let exchanged = send(.hello) && send(.hello, guest: true) && send(.accept)
    #expect(exchanged && !a.linked && !b.linked)
    let unpaired = b.packet(.water)
    #expect(unpaired == nil)
    let ok = send(.accept, guest: true) && send(.wave) && send(.coffee, guest: true) && send(.water)
    #expect(ok && a.linked && b.linked)
    let voted = send(.lunch) && send(.rice) && send(.noodles, guest: true)
    #expect(voted && a.myVote == b.peerVote && b.myVote == a.peerVote)
    let during = b.packet(.salad)
    #expect(during == nil)
    let refused = send(.inviteBreak) && send(.decline, guest: true)
    #expect(refused && !a.breaking && !b.breaking)
    let agreed = send(.inviteBreak, guest: true) && send(.joinBreak)
    #expect(agreed && a.breaking && b.breaking)
    let returned = send(.returned, guest: true)
    #expect(returned && !a.breaking && !b.breaking)
    let packetA = a.packet(.inviteBreak)
    let packetB = b.packet(.inviteBreak)
    let simultaneousA = try #require(packetA)
    let simultaneousB = try #require(packetB)
    let inboundA = a.receive(simultaneousB)
    let inboundB = b.receive(simultaneousA)
    #expect(inboundA == .inviteBreak && inboundB == .inviteBreak && a.breaking && b.breaking)
    let bad = a.receive(Data([81, 1, 1, 2]))
    #expect(bad == nil)
    let gone = send(.leave)
    #expect(gone && !a.linked && !b.linked)
    let after = a.packet(.lunch)
    #expect(after == nil)
}
