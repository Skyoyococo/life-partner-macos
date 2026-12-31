import BuddyCore
import Testing

@Test func contextOnlyActionValidForMatchedApp() {
    let examples = [
        "com.openai.codex", "com.colliderli.iina", "com.apple.Music", "com.spotify.client", "com.apple.Preview",
        "com.apple.Safari", "org.videolan.vlc", "com.apple.Terminal",
    ]
    let titles: [RemoteDeck] = [.code, .movie, .music, .music, .reader, .browser, .movie, .general]
    for (bundle, category) in zip(examples, titles) {
        #expect(RemoteDeck.showing(bundle) == category)
        #expect(RemoteDeck.showing(bundle, disabled: [category.rawValue]) == .general)
        #expect(!category.accepts("run", from: category.id, bundle: bundle))
        for a in RemoteDeck.Action.allCases {
            #expect(!category.accepts(a.rawValue, from: "other", bundle: bundle))
        }
    }
    #expect(RemoteDeck.movie.accepts("earlier", from: "movie", bundle: "com.colliderli.iina"))
    #expect(!RemoteDeck.movie.accepts("earlier", from: "movie", bundle: "com.apple.Music"))
    #expect(!RemoteDeck.movie.accepts("faster", from: "movie", bundle: "org.videolan.vlc"))
    #expect(RemoteDeck.reader.accepts("next", from: "reader", bundle: "com.apple.Preview"))
    #expect(PhoneInstruction.Command.adaptive.permission == .adaptive)
    #expect(PhoneInstruction.Command.duty.permission == .duty)
}
