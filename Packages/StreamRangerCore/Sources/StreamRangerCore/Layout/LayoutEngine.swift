import Foundation

public struct ParticipantSlotFrame: Sendable, Hashable {
    public let participantID: UUID
    public let rect: NormalizedRect
    public let zIndex: Int
    public let cornerRadius: Double
    public let showsNameTag: Bool

    public init(
        participantID: UUID,
        rect: NormalizedRect,
        zIndex: Int = 0,
        cornerRadius: Double = 14,
        showsNameTag: Bool = true
    ) {
        self.participantID = participantID
        self.rect = rect
        self.zIndex = zIndex
        self.cornerRadius = cornerRadius
        self.showsNameTag = showsNameTag
    }
}

/// Pure deterministic layout geometry calculator supporting 1 to 10 on-stage participants
/// across both 16:9 landscape and 9:16 portrait canvases.
public struct LayoutEngine: Sendable {
    public init() {}

    public func computeFrames(
        participants: [Participant],
        template: LayoutTemplate,
        orientation: CanvasOrientation,
        customSlots: [NormalizedRect] = [],
        outerMargin: Double = 0.025,
        spacing: Double = 0.016
    ) -> [ParticipantSlotFrame] {
        let onStage = Array(
            participants
                .filter { $0.placement == .onStage && !$0.isVideoHidden }
                .prefix(Participant.maxOnStageCount)
        )
        guard !onStage.isEmpty else { return [] }

        switch template {
        case .solo:
            let primary = onStage.first(where: \.isSpotlighted) ?? onStage[0]
            return [
                ParticipantSlotFrame(
                    participantID: primary.id,
                    rect: NormalizedRect(x: 0, y: 0, width: 1, height: 1),
                    zIndex: 0,
                    cornerRadius: 0,
                    showsNameTag: false
                )
            ]

        case .sideBySide:
            return computeSplitLayout(participants: Array(onStage.prefix(2)), orientation: orientation, margin: outerMargin, spacing: spacing)

        case .pictureInPicture:
            return computePiPLayout(participants: onStage, orientation: orientation, margin: outerMargin)

        case .screenWithHost:
            return computeScreenLayout(participants: onStage, orientation: orientation, margin: outerMargin, spacing: spacing, singleHostOnly: true)

        case .screenWithStrip:
            return computeScreenLayout(participants: onStage, orientation: orientation, margin: outerMargin, spacing: spacing, singleHostOnly: false)

        case .custom where !customSlots.isEmpty:
            return zip(onStage, customSlots).enumerated().map { idx, pair in
                ParticipantSlotFrame(
                    participantID: pair.0.id,
                    rect: clampRect(pair.1),
                    zIndex: idx,
                    cornerRadius: 12
                )
            }

        case .grid, .custom:
            return computeGridLayout(participants: onStage, orientation: orientation, margin: outerMargin, spacing: spacing)
        }
    }

    private func computeSplitLayout(
        participants: [Participant],
        orientation: CanvasOrientation,
        margin: Double,
        spacing: Double
    ) -> [ParticipantSlotFrame] {
        if participants.count == 1 {
            return [
                ParticipantSlotFrame(
                    participantID: participants[0].id,
                    rect: NormalizedRect(x: margin, y: margin, width: 1 - 2 * margin, height: 1 - 2 * margin),
                    cornerRadius: 16
                )
            ]
        }

        switch orientation {
        case .landscape:
            let tileW = (1.0 - 2 * margin - spacing) / 2.0
            let tileH = 1.0 - 2 * margin
            return [
                ParticipantSlotFrame(
                    participantID: participants[0].id,
                    rect: NormalizedRect(x: margin, y: margin, width: tileW, height: tileH)
                ),
                ParticipantSlotFrame(
                    participantID: participants[1].id,
                    rect: NormalizedRect(x: margin + tileW + spacing, y: margin, width: tileW, height: tileH)
                )
            ]
        case .portrait:
            let tileW = 1.0 - 2 * margin
            let tileH = (1.0 - 2 * margin - spacing) / 2.0
            return [
                ParticipantSlotFrame(
                    participantID: participants[0].id,
                    rect: NormalizedRect(x: margin, y: margin, width: tileW, height: tileH)
                ),
                ParticipantSlotFrame(
                    participantID: participants[1].id,
                    rect: NormalizedRect(x: margin, y: margin + tileH + spacing, width: tileW, height: tileH)
                )
            ]
        }
    }

    private func computePiPLayout(
        participants: [Participant],
        orientation: CanvasOrientation,
        margin: Double
    ) -> [ParticipantSlotFrame] {
        let primary = participants.first(where: { $0.kind == .screenShare || $0.isSpotlighted }) ?? participants[0]
        let secondary = participants.first(where: { $0.id != primary.id })

        var result = [
            ParticipantSlotFrame(
                participantID: primary.id,
                rect: NormalizedRect(x: 0, y: 0, width: 1, height: 1),
                zIndex: 0,
                cornerRadius: 0,
                showsNameTag: false
            )
        ]

        if let secondary {
            let pipW: Double = orientation == .landscape ? 0.24 : 0.34
            let pipH: Double = orientation == .landscape ? 0.26 : 0.20
            let inset = margin + 0.015
            result.append(
                ParticipantSlotFrame(
                    participantID: secondary.id,
                    rect: NormalizedRect(
                        x: 1.0 - pipW - inset,
                        y: 1.0 - pipH - inset,
                        width: pipW,
                        height: pipH
                    ),
                    zIndex: 10,
                    cornerRadius: 16
                )
            )
        }
        return result
    }

    private func computeScreenLayout(
        participants: [Participant],
        orientation: CanvasOrientation,
        margin: Double,
        spacing: Double,
        singleHostOnly: Bool
    ) -> [ParticipantSlotFrame] {
        let primary = participants.first(where: { $0.kind == .screenShare || $0.kind == .mediaClip }) ?? participants[0]
        let others = participants.filter { $0.id != primary.id }
        let stripParticipants = singleHostOnly ? Array(others.prefix(1)) : Array(others.prefix(5))

        if stripParticipants.isEmpty {
            return [
                ParticipantSlotFrame(
                    participantID: primary.id,
                    rect: NormalizedRect(x: margin, y: margin, width: 1 - 2 * margin, height: 1 - 2 * margin),
                    cornerRadius: 14
                )
            ]
        }

        var frames: [ParticipantSlotFrame] = []
        switch orientation {
        case .landscape:
            let contentW = 1.0 - 2 * margin - spacing
            let contentH = 1.0 - 2 * margin
            let primaryW = contentW * 0.74
            let stripW = contentW - primaryW

            frames.append(
                ParticipantSlotFrame(
                    participantID: primary.id,
                    rect: NormalizedRect(x: margin, y: margin, width: primaryW, height: contentH),
                    zIndex: 0,
                    cornerRadius: 14,
                    showsNameTag: false
                )
            )

            let count = stripParticipants.count
            let tileH = (contentH - spacing * Double(count - 1)) / Double(count)
            for (index, participant) in stripParticipants.enumerated() {
                let y = margin + Double(index) * (tileH + spacing)
                frames.append(
                    ParticipantSlotFrame(
                        participantID: participant.id,
                        rect: NormalizedRect(x: margin + primaryW + spacing, y: y, width: stripW, height: tileH),
                        zIndex: 1
                    )
                )
            }

        case .portrait:
            let contentW = 1.0 - 2 * margin
            let contentH = 1.0 - 2 * margin - spacing
            let primaryH = contentH * 0.62
            let stripH = contentH - primaryH

            frames.append(
                ParticipantSlotFrame(
                    participantID: primary.id,
                    rect: NormalizedRect(x: margin, y: margin, width: contentW, height: primaryH),
                    zIndex: 0,
                    cornerRadius: 14,
                    showsNameTag: false
                )
            )

            let count = stripParticipants.count
            let tileW = (contentW - spacing * Double(count - 1)) / Double(count)
            for (index, participant) in stripParticipants.enumerated() {
                let x = margin + Double(index) * (tileW + spacing)
                frames.append(
                    ParticipantSlotFrame(
                        participantID: participant.id,
                        rect: NormalizedRect(x: x, y: margin + primaryH + spacing, width: tileW, height: stripH),
                        zIndex: 1
                    )
                )
            }
        }
        return frames
    }

    private func computeGridLayout(
        participants: [Participant],
        orientation: CanvasOrientation,
        margin: Double,
        spacing: Double
    ) -> [ParticipantSlotFrame] {
        let count = participants.count
        let (cols, rows) = gridDimensions(for: count, orientation: orientation)

        let totalW = 1.0 - 2 * margin
        let totalH = 1.0 - 2 * margin
        let rowH = (totalH - spacing * Double(rows - 1)) / Double(rows)

        var frames: [ParticipantSlotFrame] = []
        var cursor = 0

        for row in 0..<rows {
            let remaining = count - cursor
            let remainingRows = rows - row
            let itemsInRow = (remaining + remainingRows - 1) / remainingRows
            let rowTileW = (totalW - spacing * Double(cols - 1)) / Double(cols)
            let occupiedW = Double(itemsInRow) * rowTileW + Double(max(0, itemsInRow - 1)) * spacing
            let startX = margin + (totalW - occupiedW) / 2.0
            let y = margin + Double(row) * (rowH + spacing)

            for col in 0..<itemsInRow where cursor < count {
                let x = startX + Double(col) * (rowTileW + spacing)
                frames.append(
                    ParticipantSlotFrame(
                        participantID: participants[cursor].id,
                        rect: NormalizedRect(x: x, y: y, width: rowTileW, height: rowH),
                        zIndex: 0,
                        cornerRadius: count == 1 ? 16 : 12
                    )
                )
                cursor += 1
            }
        }
        return frames
    }

    private func gridDimensions(for count: Int, orientation: CanvasOrientation) -> (cols: Int, rows: Int) {
        switch orientation {
        case .landscape:
            switch count {
            case 1: return (1, 1)
            case 2: return (2, 1)
            case 3, 4: return (2, 2)
            case 5, 6: return (3, 2)
            case 7, 8, 9: return (3, 3)
            default: return (4, 3) // up to 10 participants: 4 + 3 + 3
            }
        case .portrait:
            switch count {
            case 1: return (1, 1)
            case 2: return (1, 2)
            case 3: return (1, 3)
            case 4: return (2, 2)
            case 5, 6: return (2, 3)
            case 7, 8: return (2, 4)
            default: return (2, 5) // up to 10 participants: 2 x 5 vertical grid
            }
        }
    }

    private func clampRect(_ r: NormalizedRect) -> NormalizedRect {
        let x = max(0, min(1, r.x))
        let y = max(0, min(1, r.y))
        let w = max(0.05, min(1 - x, r.width))
        let h = max(0.05, min(1 - y, r.height))
        return NormalizedRect(x: x, y: y, width: w, height: h)
    }
}
