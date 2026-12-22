import SwiftUI

/// 多模态高光波峰时间轴 + 单手左右微调把手组件
struct HighlightTimelineBar: View {
    let totalDuration: Double
    let scores: [Double]
    let startTime: Double
    let endTime: Double
    let onRangeChanged: (Double, Double) -> Void

    private let accentCoral = Color(red: 1.0, green: 0.42, blue: 0.29)

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("高光区间：\(ByteFormatterHelper.durationString(seconds: startTime)) - \(ByteFormatterHelper.durationString(seconds: endTime))")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("拖动左右把手可多留前后缓冲")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let startX = CGFloat(startTime / max(1, totalDuration)) * width
                let endX = CGFloat(endTime / max(1, totalDuration)) * width
                let boxWidth = max(16, endX - startX)

                ZStack(alignment: .leading) {
                    // 底层全片高光评分波形柱
                    waveformBars(totalWidth: width, height: geo.size.height)

                    // 选中高光区间高亮框
                    RoundedRectangle(cornerRadius: 8)
                        .fill(accentCoral.opacity(0.22))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(accentCoral, lineWidth: 2.5)
                        )
                        .frame(width: boxWidth, height: geo.size.height)
                        .offset(x: startX)

                    // 左微调把手
                    trimHandle
                        .offset(x: max(0, startX - 10))
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    let ratio = min(1, max(0, value.location.x / width))
                                    let proposedStart = Double(ratio) * totalDuration
                                    onRangeChanged(min(proposedStart, endTime - 2.0), endTime)
                                }
                        )

                    // 右微调把手
                    trimHandle
                        .offset(x: min(width - 20, max(0, endX - 10)))
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    let ratio = min(1, max(0, value.location.x / width))
                                    let proposedEnd = Double(ratio) * totalDuration
                                    onRangeChanged(startTime, max(proposedEnd, startTime + 2.0))
                                }
                        )
                }
            }
            .frame(height: 46)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func waveformBars(totalWidth: CGFloat, height: CGFloat) -> some View {
        let sampled = downsampleScores(targetCount: 48)
        return HStack(alignment: .center, spacing: 2) {
            ForEach(Array(sampled.enumerated()), id: \.offset) { idx, val in
                let barTime = (Double(idx) / Double(max(1, sampled.count))) * totalDuration
                let inRange = (barTime >= startTime && barTime <= endTime)
                Capsule()
                    .fill(inRange ? accentCoral : Color.gray.opacity(0.32))
                    .frame(height: max(6, CGFloat(val) * (height - 8)))
            }
        }
        .frame(width: totalWidth, height: height)
    }

    private var trimHandle: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(accentCoral)
            .frame(width: 20, height: 46)
            .overlay(
                Capsule()
                    .fill(Color.white)
                    .frame(width: 3, height: 18)
            )
    }

    private func downsampleScores(targetCount: Int) -> [Double] {
        guard !scores.isEmpty else {
            return Array(repeating: 0.35, count: targetCount)
        }
        if scores.count <= targetCount {
            return scores
        }
        var output: [Double] = []
        output.reserveCapacity(targetCount)
        let chunkSize = Double(scores.count) / Double(targetCount)
        for i in 0..<targetCount {
            let s = Int(Double(i) * chunkSize)
            let e = min(scores.count, max(s + 1, Int(Double(i + 1) * chunkSize)))
            let peak = scores[s..<e].max() ?? 0.2
            output.append(peak)
        }
        return output
    }
}
