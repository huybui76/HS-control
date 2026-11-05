import AppKit
import SwiftUI
import HSControlCore

/// Vẽ nội dung timeline. Tách khỏi phần mouse/scroll để file < 500 dòng.
extension TimelineView {

    func drawEmptyState(context: CGContext) {
        let text = Loc.t("timeline.empty")
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor(Theme.dim)
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        let point = CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        (text as NSString).draw(at: point, withAttributes: attributes)
    }

    func drawRows(context: CGContext) {
        context.setLineWidth(1)
        for row in rows {
            if row.lane.kind == .audio {
                context.setFillColor(NSColor(Theme.panel2).withAlphaComponent(0.4).cgColor)
                context.fill(CGRect(x: Self.gutterWidth, y: row.y, width: bounds.width, height: row.height))
            }
            context.setStrokeColor(NSColor(Theme.line).withAlphaComponent(0.7).cgColor)
            context.move(to: CGPoint(x: 0, y: row.y))
            context.addLine(to: CGPoint(x: bounds.width, y: row.y))
            context.strokePath()
        }
    }

    func drawRuler(context: CGContext) {
        context.setFillColor(NSColor(Theme.panel).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: bounds.width, height: Self.rulerHeight))

        let secondsPerTick = tickInterval()
        let firstTick = floor(Double(viewStartSeconds) / secondsPerTick) * secondsPerTick
        let endSeconds = Double(viewStartSeconds) + Double(contentWidth / pixelsPerSecond)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .medium),
            .foregroundColor: NSColor(Theme.dim)
        ]

        var tick = firstTick
        while tick <= endSeconds {
            let x = Self.gutterWidth + (CGFloat(tick) - viewStartSeconds) * pixelsPerSecond
            if x >= Self.gutterWidth {
                context.setStrokeColor(NSColor(Theme.line).cgColor)
                context.setLineWidth(1)
                context.move(to: CGPoint(x: x, y: 0))
                context.addLine(to: CGPoint(x: x, y: bounds.height))
                context.strokePath()

                (formatRuler(seconds: tick) as NSString).draw(
                    at: CGPoint(x: x + 3, y: 7),
                    withAttributes: attributes
                )
            }
            tick += secondsPerTick
        }
    }

    func tickInterval() -> Double {
        let candidates: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        let targetPixels: CGFloat = 70
        for candidate in candidates {
            if CGFloat(candidate) * pixelsPerSecond >= targetPixels { return candidate }
        }
        return 600
    }

    func formatRuler(seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    func drawCues(context: CGContext, folder: Folder) {
        let flattened = folder.flattenedCues()
        guard !flattened.isEmpty else { return }
        let startFrame = viewStartSeconds * CGFloat(fps.value)
        let endFrame = (viewStartSeconds + contentWidth / pixelsPerSecond) * CGFloat(fps.value)

        let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .medium)
        let textColor = NSColor(Theme.text)

        for cue in flattened {
            let cueFrame = CGFloat(cue.placement.frame)
            let durationFrames = CGFloat(max(cue.placement.durationFrames, 0))
            if cueFrame + durationFrames < startFrame || cueFrame > endFrame { continue }

            guard let row = row(forLaneName: cue.placement.laneName) else { continue }
            let x = x(forFrame: Double(cueFrame))
            let width = durationFrames > 0
                ? max(3, durationFrames / CGFloat(fps.value) * pixelsPerSecond)
                : 4

            let isSelected = selectedCueIDs.contains(cue.placement.id)
            let color = cueColor(cue.definition)
            let rect = CGRect(x: x, y: row.y + 5, width: max(3, width), height: row.height - 10)

            context.setFillColor(color.withAlphaComponent(cue.placement.isEnabled ? 0.85 : 0.25).cgColor)
            context.fill(rect)
            if isSelected {
                context.setStrokeColor(NSColor(Theme.text).cgColor)
                context.setLineWidth(1.5)
                context.stroke(rect.insetBy(dx: 0.75, dy: 0.75))
            }

            let labelWidth = width - 6
            if labelWidth > 24 {
                let text = cue.definition.name as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
                let size = text.size(withAttributes: attributes)
                if size.width <= labelWidth {
                    text.draw(
                        at: CGPoint(x: x + 3, y: row.y + row.height / 2 - size.height / 2),
                        withAttributes: attributes
                    )
                }
            }
        }
    }

    func cueColor(_ definition: CueDefinition) -> NSColor {
        if let hex = definition.color { return NSColor(Color(hex: hex)) }
        switch definition.mode {
        case .trigger: return NSColor(Theme.accent)
        case .piano: return NSColor(Theme.blue)
        case .float: return NSColor(Theme.yellow)
        }
    }

    func drawAudioClips(context: CGContext, folder: Folder) {
        for clip in folder.audioClips {
            guard let row = row(forLaneID: clip.laneID), row.lane.kind == .audio else { continue }
            let x = x(forFrame: clip.timelineStart * fps.value)
            let width = CGFloat(clip.duration) * pixelsPerSecond
            guard width > 0, x + width >= Self.gutterWidth, x <= bounds.width else { continue }

            let rect = CGRect(x: x, y: row.y + 3, width: width, height: row.height - 6)
            let baseColor = clip.type == .music ? NSColor(Theme.green) : NSColor(Theme.blue)
            context.setFillColor(baseColor.withAlphaComponent(clip.isMuted ? 0.12 : 0.22).cgColor)
            context.fill(rect)
            context.setStrokeColor(baseColor.withAlphaComponent(0.75).cgColor)
            context.setLineWidth(selectedClipID == clip.id ? 2 : 1)
            context.stroke(rect)

            // Waveform phải bị CLIP trong rect của clip: nếu không, các bucket lẻ sẽ tràn
            // ra ngoài mép clip (đặc biệt khi zoom thấp / clip bị trim).
            context.saveGState()
            context.clip(to: rect.insetBy(dx: 1, dy: 1))
            drawWaveform(context: context, clip: clip, rect: rect, color: baseColor)
            context.restoreGState()
            drawClipLabel(context: context, clip: clip, rect: rect)

            context.setFillColor(baseColor.withAlphaComponent(0.9).cgColor)
            context.fill(CGRect(x: rect.minX, y: rect.minY, width: 2.5, height: rect.height))
            context.fill(CGRect(x: rect.maxX - 2.5, y: rect.minY, width: 2.5, height: rect.height))
        }
    }

    func drawWaveform(context: CGContext, clip: AudioClip, rect: CGRect, color: NSColor) {
        guard let levels = peaks[clip.songID], !levels.isEmpty else { return }
        guard let song = songLookup[clip.songID], song.duration > 0 else { return }

        let samplesPerPixel = (clip.sourceEnd - clip.sourceStart) * song.sampleRate / Double(max(1, rect.width))
        guard let level = WaveformStore.level(for: levels, samplesPerPixel: samplesPerPixel) else { return }
        let buckets = level.buckets
        guard !buckets.isEmpty else { return }

        let startIndex = max(0, Int(clip.sourceStart / song.duration * Double(buckets.count)))
        let endIndex = min(buckets.count, Int(clip.sourceEnd / song.duration * Double(buckets.count)))
        guard endIndex > startIndex else { return }

        let midY = rect.midY
        let halfHeight = rect.height / 2 - 1
        let pixelsPerBucket = rect.width / CGFloat(endIndex - startIndex)

        context.setFillColor(color.withAlphaComponent(0.75).cgColor)
        var index = startIndex
        var x = rect.minX
        while index < endIndex {
            let bucket = buckets[index]
            let top = midY + CGFloat(bucket.max) * halfHeight
            let bottom = midY + CGFloat(bucket.min) * halfHeight
            context.fill(CGRect(x: x, y: bottom, width: max(1, pixelsPerBucket) + 0.5, height: max(0.6, top - bottom)))
            x += max(1, pixelsPerBucket)
            index += 1
        }
    }

    func drawClipLabel(context: CGContext, clip: AudioClip, rect: CGRect) {
        let name = songLookup[clip.songID]?.name ?? Loc.t("audio.missing")
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor(Theme.text)
        ]
        let text = name as NSString
        let size = text.size(withAttributes: attributes)
        guard size.width < rect.width - 10, rect.height > size.height + 4 else { return }
        text.draw(at: CGPoint(x: rect.minX + 5, y: rect.maxY - size.height - 2), withAttributes: attributes)
    }

    func drawGutter(context: CGContext) {
        context.setFillColor(NSColor(Theme.panel).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: Self.gutterWidth, height: bounds.height))

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor(Theme.dim)
        ]
        for row in rows {
            let color: NSColor
            switch row.lane.kind {
            case .video: color = NSColor(Theme.blue)
            case .audio: color = NSColor(Theme.green)
            case .record: color = NSColor(Theme.accent)
            }
            context.setFillColor(color.withAlphaComponent(0.9).cgColor)
            context.fill(CGRect(x: 10, y: row.y + row.height / 2 - 6, width: 3, height: 12))
            (row.lane.name as NSString).draw(
                at: CGPoint(x: 20, y: row.y + row.height / 2 - 6),
                withAttributes: attributes
            )
        }

        context.setStrokeColor(NSColor(Theme.line).cgColor)
        context.setLineWidth(1)
        context.move(to: CGPoint(x: Self.gutterWidth, y: 0))
        context.addLine(to: CGPoint(x: Self.gutterWidth, y: bounds.height))
        context.strokePath()
    }
}
