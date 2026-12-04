import CoreGraphics
import Foundation
import Testing
@testable import StreamRangerAI

@Suite("StreamRangerAI Tests")
struct StreamRangerAITests {

    @Test("AIBackgroundGenerator saves PNG studio backdrop using on-device backend or procedural fallback")
    func testAIBackgroundGenerator() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StreamRangerAITests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        struct MockBackend: LocalImageModelBackend {
            func generateImage(prompt: String, style: AIBackgroundStyleChoice) async throws -> CGImage {
                AIBackgroundGenerator.renderProceduralStudioBackdrop(prompt: prompt, size: CGSize(width: 640, height: 360))
            }
        }

        let generator = AIBackgroundGenerator(outputDirectory: tmpDir, customBackend: MockBackend())
        let asset = try await generator.generateBackdrop(prompt: "Warm minimalist podcast studio with neon accents", style: .illustration)

        #expect(asset.isAIGenerated == true)
        #expect(FileManager.default.fileExists(atPath: asset.filePath))
        #expect(asset.prompt?.contains("podcast") == true)
    }

    @Test("AIClipEngine ranks transcript segments into structured short-form clip candidates")
    func testAIClipEngineSuggestionRanking() async {
        let engine = AIClipEngine()
        let segments = [
            TranscriptSegment(startSeconds: 0, endSeconds: 18, text: "Hey everyone, welcome in while we get levels set up."),
            TranscriptSegment(startSeconds: 20, endSeconds: 52, text: "Here is the most important breakthrough tip for our live demo launch! Watch how Metal switches 16:9 to 9:16 instantly."),
            TranscriptSegment(startSeconds: 60, endSeconds: 85, text: "Thanks for watching today, see you next week.")
        ]

        let clips = await engine.suggestClips(from: segments, maxClips: 2, preferOnDeviceLLM: false)
        #expect(clips.count == 2)
        #expect(clips[0].score >= clips[1].score)
        #expect(clips[0].startSeconds >= 18 && clips[0].endSeconds <= 60)
    }
}
