import Foundation
import FoundationModels
import Speech
import StreamRangerCore

public struct TranscriptSegment: Codable, Sendable, Hashable {
    public let startSeconds: Double
    public let endSeconds: Double
    public let text: String

    public init(startSeconds: Double, endSeconds: Double, text: String) {
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.text = text
    }
}

public struct AIClipCandidate: Codable, Sendable, Identifiable, Hashable {
    public let id: UUID
    public let title: String
    public let hookCaption: String
    public let startSeconds: Double
    public let endSeconds: Double
    public let score: Int
    public let reason: String

    public init(
        id: UUID = UUID(),
        title: String,
        hookCaption: String,
        startSeconds: Double,
        endSeconds: Double,
        score: Int,
        reason: String
    ) {
        self.id = id
        self.title = title
        self.hookCaption = hookCaption
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.score = score
        self.reason = reason
    }

    public var durationSeconds: Double {
        max(0, endSeconds - startSeconds)
    }
}

@Generable
private struct GeneratedClipSuggestion {
    @Guide(description: "Punchy short-form title under 60 characters")
    var title: String

    @Guide(description: "Opening hook caption to overlay on the vertical clip")
    var hookCaption: String

    @Guide(description: "Start timestamp in seconds")
    var startSeconds: Double

    @Guide(description: "End timestamp in seconds, 15 to 60 seconds after startSeconds")
    var endSeconds: Double

    @Guide(description: "Engagement score from 1 to 100")
    var score: Int

    @Guide(description: "Brief explanation of why this moment makes a great short clip")
    var reason: String
}

@Generable
private struct GeneratedClipBatch {
    var clips: [GeneratedClipSuggestion]
}

/// 100% on-device Apple Silicon AI Clips engine powered by Apple's `FoundationModels`
/// (`LanguageModelSession` + `@Generable`) and `Speech` (`SpeechAnalyzer` / `SpeechTranscriber`),
/// with a deterministic heuristic scorer fallback when on-device LLM is unavailable.
public actor AIClipEngine {
    public init() {}

    public func isOnDeviceModelAvailable() -> Bool {
        if case .available = SystemLanguageModel.default.availability {
            return true
        }
        return false
    }

    /// Analyzes time-aligned transcript segments on-device and proposes ranked short-form clips.
    public func suggestClips(
        from segments: [TranscriptSegment],
        maxClips: Int = 3,
        preferOnDeviceLLM: Bool = true
    ) async -> [AIClipCandidate] {
        guard !segments.isEmpty else { return [] }

        if preferOnDeviceLLM, isOnDeviceModelAvailable() {
            do {
                let transcriptBlock = segments
                    .map { String(format: "[%.1fs-%.1fs] %@", $0.startSeconds, $0.endSeconds, $0.text) }
                    .joined(separator: "\n")

                let session = LanguageModelSession(
                    instructions: "You are a live-broadcast short-form video producer. Pick the top \(maxClips) most engaging 15-60 second highlight clips from the timestamped transcript."
                )
                let response = try await session.respond(
                    to: "Analyze this livestream transcript and select up to \(maxClips) highlight clips:\n\(transcriptBlock)",
                    generating: GeneratedClipBatch.self
                )

                let maxTime = segments.map(\.endSeconds).max() ?? 60
                let mapped = response.content.clips
                    .prefix(maxClips)
                    .map { item -> AIClipCandidate in
                        let start = max(0, min(item.startSeconds, maxTime))
                        let end = max(start + 5, min(item.endSeconds, maxTime))
                        return AIClipCandidate(
                            title: item.title,
                            hookCaption: item.hookCaption,
                            startSeconds: start,
                            endSeconds: end,
                            score: max(1, min(100, item.score)),
                            reason: item.reason
                        )
                    }
                    .sorted { $0.score > $1.score }

                if !mapped.isEmpty {
                    return mapped
                }
            } catch {
                // Fall through cleanly to local heuristic ranker
            }
        }

        return heuristicSuggestClips(from: segments, maxClips: maxClips)
    }

    private func heuristicSuggestClips(from segments: [TranscriptSegment], maxClips: Int) -> [AIClipCandidate] {
        let highlightKeywords = ["secret", "launch", "best", "how to", "demo", "live", "tip", "amazing", "important", "question", "why", "breakthrough"]
        var candidates: [AIClipCandidate] = []
        var idx = 0

        while idx < segments.count {
            let start = segments[idx].startSeconds
            var end = segments[idx].endSeconds
            var combined = segments[idx].text
            var cursor = idx + 1

            while cursor < segments.count && (segments[cursor].endSeconds - start) <= 45.0 {
                end = segments[cursor].endSeconds
                combined += " " + segments[cursor].text
                cursor += 1
            }

            let lower = combined.lowercased()
            let keywordHits = highlightKeywords.filter { lower.contains($0) }.count
            let punctuationBoost = (combined.contains("!") || combined.contains("?")) ? 12 : 0
            let lengthScore = min(25, combined.count / 12)
            let score = min(99, 55 + keywordHits * 11 + punctuationBoost + lengthScore)

            let snippet = combined.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = snippet.count > 48 ? String(snippet.prefix(48)) + "…" : snippet
            candidates.append(
                AIClipCandidate(
                    title: title,
                    hookCaption: title,
                    startSeconds: start,
                    endSeconds: max(start + 5, end),
                    score: score,
                    reason: keywordHits > 0
                        ? "High-signal topic moment with \(keywordHits) engagement cues"
                        : "Self-contained spoken segment suitable for 9:16 short-form clip"
                )
            )
            idx = max(idx + 1, cursor)
        }

        return Array(candidates.sorted { $0.score > $1.score }.prefix(maxClips))
    }
}
