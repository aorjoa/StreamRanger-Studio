import Foundation
import Testing
@testable import StreamRangerCore

@Suite("StreamRangerCore Tests")
struct StreamRangerCoreTests {

    @Test("LayoutEngine computes non-overlapping grid frames for 1 to 10 participants in 16:9 and 9:16")
    func testGridLayoutsUpToTenParticipants() {
        let engine = LayoutEngine()
        for orientation in CanvasOrientation.allCases {
            for count in 1...10 {
                let participants = (0..<count).map { idx in
                    Participant(
                        displayName: "Guest \(idx + 1)",
                        kind: idx == 0 ? .localCamera : .remoteGuest,
                        placement: .onStage
                    )
                }

                let frames = engine.computeFrames(
                    participants: participants,
                    template: .grid,
                    orientation: orientation
                )

                #expect(frames.count == count)

                for i in 0..<frames.count {
                    let r = frames[i].rect
                    #expect(r.minX >= 0 && r.minY >= 0)
                    #expect(r.maxX <= 1.0001 && r.maxY <= 1.0001)
                    #expect(r.width > 0.05 && r.height > 0.05)

                    for j in (i + 1)..<frames.count {
                        #expect(!r.intersects(frames[j].rect), "Overlap detected for count=\(count) orientation=\(orientation)")
                    }
                }
            }
        }
    }

    @Test("LayoutEngine enforces 10-participant on-stage cap and ignores greenroom guests")
    func testOnStageCapAndGreenroomFiltering() {
        let engine = LayoutEngine()
        var participants: [Participant] = (0..<12).map { idx in
            Participant(displayName: "OnStage \(idx)", kind: .remoteGuest, placement: .onStage)
        }
        participants.append(Participant(displayName: "Backstage", kind: .remoteGuest, placement: .greenroom))

        let frames = engine.computeFrames(participants: participants, template: .grid, orientation: .landscape)
        #expect(frames.count == Participant.maxOnStageCount)
    }

    @Test("Screen with strip layout gives spotlight to screen share")
    func testScreenWithStripLayout() {
        let engine = LayoutEngine()
        let host = Participant(displayName: "Host", kind: .localCamera, placement: .onStage)
        let screen = Participant(displayName: "Demo Screen", kind: .screenShare, placement: .onStage)
        let guest = Participant(displayName: "Guest", kind: .remoteGuest, placement: .onStage)

        let frames = engine.computeFrames(
            participants: [host, screen, guest],
            template: .screenWithStrip,
            orientation: .landscape
        )
        #expect(frames.count == 3)
        let screenFrame = frames.first { $0.participantID == screen.id }
        let hostFrame = frames.first { $0.participantID == host.id }
        #expect(screenFrame != nil && hostFrame != nil)
        #expect(screenFrame!.rect.width > hostFrame!.rect.width * 2.0)
    }

    @Test("StudioRepository saves and reloads reusable studios and scene folders atomically")
    func testStudioRepositoryPersistence() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StreamRangerCoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let repo = StudioRepository(directoryURL: tmpDir)
        var doc = try await repo.loadOrCreateDefault()
        #expect(doc.studios.count == 2)
        #expect(doc.studios[0].sceneFolders.count == 3)

        let newFolder = SceneFolder(name: "Sponsor Breaks", scenes: [StudioScene(name: "Sponsor Card", layout: .solo)])
        doc.studios[0].sceneFolders.append(newFolder)
        try await repo.save(doc)

        let reloaded = try await repo.loadOrCreateDefault()
        #expect(reloaded.studios[0].sceneFolders.count == 4)
        #expect(reloaded.studios[0].sceneFolders.last?.name == "Sponsor Breaks")
    }

    @Test("InMemorySecretStore and AppStorageSecretStore save, load, and delete stream keys")
    func testSecretStore() throws {
        let store = InMemorySecretStore()
        try store.saveSecret("live_secret_123", forKey: "yt.main")
        #expect(try store.loadSecret(forKey: "yt.main") == "live_secret_123")
        try store.deleteSecret(forKey: "yt.main")
        #expect(try store.loadSecret(forKey: "yt.main") == nil)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StreamRangerKeysTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fileStore = AppStorageSecretStore(directoryURL: tmpDir)
        try fileStore.saveSecret("yt_key_abc", forKey: "yt.live")

        let reloaded = AppStorageSecretStore(directoryURL: tmpDir)
        #expect(try reloaded.loadSecret(forKey: "yt.live") == "yt_key_abc")
        try reloaded.deleteSecret(forKey: "yt.live")
        #expect(try reloaded.loadSecret(forKey: "yt.live") == nil)
    }
}
