import Foundation
import Testing
@testable import KodaCore

/// CloudKit itself needs an iCloud account, so what is checked here is what the devices must agree on to
/// find each other's files: the name a profile syncs under, and that a TV's file is told from the rest.
@MainActor
struct CloudKitMirrorTests {
    @Test func aSignedInProfileSyncsUnderItsAccountAndOthersShareOne() {
        var account = KodaProfile(kind: .youtube, name: "Vul")
        account.datasyncId = "1234||0"
        #expect(account.syncKey == "account-1234__0")
        #expect(KodaProfile(kind: .device, name: "Guest").syncKey == "device")
        #expect(LibrarySync.safeName(account.syncKey) == account.syncKey)
    }

    @Test func anAppleTVsFilesAreToldByTheirName() {
        let device = CloudKitMirror.tvPrefix + UUID().uuidString
        #expect(device.hasPrefix("tv-"))
        #expect(!"3F2A9C".hasPrefix(CloudKitMirror.tvPrefix))
    }

    /// A TV and a phone meet in a folder: the phone's library reaches the TV, and what the TV did reaches the phone.
    @Test func aTVAndAPhoneMeetThroughAFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let phoneLibrary = root.appending(path: "phone"), tvLibrary = root.appending(path: "tv"), shared = root.appending(path: "shared")
        for url in [phoneLibrary, tvLibrary, shared] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }

        let phone = Library(directory: phoneLibrary)
        let tv = Library(directory: tvLibrary)
        let video = Video(id: "abc", title: "A talk")
        phone.saveMoment(video, at: 30, quote: "the phone's moment")
        tv.saveMoment(video, at: 90, quote: "the tv's moment")

        let phoneSync = LibrarySync(library: phone, deviceID: "phone")
        let tvSync = LibrarySync(library: tv, deviceID: CloudKitMirror.tvPrefix + "one")
        await phoneSync.sync(in: shared)
        await tvSync.sync(in: shared)
        await phoneSync.sync(in: shared)

        #expect(Set(tv.savedMoments.map(\.quote)) == ["the phone's moment", "the tv's moment"])
        #expect(Set(phone.savedMoments.map(\.quote)) == ["the phone's moment", "the tv's moment"])
    }
}
