import SwiftUI
import SwiftData

struct HighlightReviewView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.modelContext) private var modelContext

    @Binding var selectedTab: AppTab
    let pendingCount: Int

    @State private var activeSegmentIndex: Int = 0
    @State private var isPreviewingFullOriginal: Bool = false

    private let accentCoral = Color(red: 1.0, green: 0.42, blue: 0.29)

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                filterPickerBar

                if let current = viewModel.reviewQueue.first {
                    reviewCardContent(for: current)
                        .id(current.id)
                        .task(id: current.id) {
                            activeSegmentIndex = 0
                            isPreviewingFullOriginal = false
                            await viewModel.analyzeSingleCandidateIfNeeded(id: current.id)
                        }
                } else {
                    emptyQueueStateView
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("刷片提纯")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        selectedTab = .vault
                    } label: {
                        Text("待清理池 (\(pendingCount))")
                            .font(.footnote.weight(.semibold))
                    }
                }
            }
        }
    }

    private var filterPickerBar: some View {
        Picker("筛选模式", selection: $viewModel.filterMode) {
            ForEach(ScanFilterMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func reviewCardContent(for candidate: VideoCandidate) -> some View {
        if candidate.analysisState == .pending || candidate.analysisState == .analyzing {
            VStack(spacing: 16) {
                Spacer()
                ProgressView()
                    .scaleEffect(1.3)
                Text("正在本机芯片离线提取宝宝笑声与正脸高光...")
                    .font(.subheadline.weight(.medium))
                Text("原片时长 \(ByteFormatterHelper.durationString(seconds: candidate.duration)) · 占用 \(ByteFormatterHelper.string(from: candidate.allocatedBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
        } else {
            let safeIdx = min(activeSegmentIndex, max(0, candidate.segments.count - 1))
            let activeSegment = candidate.segments.isEmpty ? nil : candidate.segments[safeIdx]

            VStack(spacing: 12) {
                // 1. 顶部信息与连拍皇冠标签
                topMetadataRow(candidate: candidate, segment: activeSegment)

                // 2. 循环高光视频播放器
                ZStack(alignment: .bottomTrailing) {
                    LoopingSegmentPlayerView(
                        asset: candidate.asset,
                        segment: activeSegment,
                        playFullOriginal: isPreviewingFullOriginal
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 18))

                    // 按住对比完整原片按钮
                    Text(isPreviewingFullOriginal ? "正在预览完整原片" : "按住对比原片")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(12)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in
                                    if !isPreviewingFullOriginal {
                                        isPreviewingFullOriginal = true
                                    }
                                }
                                .onEnded { _ in
                                    isPreviewingFullOriginal = false
                                }
                        )
                }
                .frame(maxHeight: .infinity)

                // 3. 多段高光标签切换 + 可选“合并为1条”开关
                if candidate.segments.count > 1 {
                    multiSegmentControlRow(candidate: candidate, safeIdx: safeIdx)
                }

                // 4. 浓缩波形高光微调把手条
                if let seg = activeSegment {
                    HighlightTimelineBar(
                        totalDuration: candidate.duration,
                        scores: candidate.timelineScores,
                        startTime: seg.startTime,
                        endTime: seg.endTime
                    ) { newStart, newEnd in
                        viewModel.updateSegmentTrim(
                            candidateID: candidate.id,
                            segmentID: seg.id,
                            newStart: newStart,
                            newEnd: newEnd
                        )
                    }
                }

                // 5. 底部单手操作双按钮
                HStack(spacing: 12) {
                    Button {
                        viewModel.skipCandidate(candidateID: candidate.id)
                    } label: {
                        Text("跳过 (留原片)")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.primary)
                    }
                    .disabled(viewModel.isExportingClip)

                    Button {
                        Task {
                            await viewModel.purifyCandidate(candidateID: candidate.id, modelContext: modelContext)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if viewModel.isExportingClip {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "scissors")
                            }
                            Text("保留 \(Int(round(candidate.selectedHighlightDuration)))秒 · 省 \(ByteFormatterHelper.string(from: candidate.estimatedSavedBytes))")
                                .fontWeight(.bold)
                        }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(accentCoral, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                    }
                    .disabled(viewModel.isExportingClip || candidate.selectedSegments.isEmpty)
                }
            }
        }
    }

    private func topMetadataRow(candidate: VideoCandidate, segment: HighlightSegment?) -> some View {
        HStack(spacing: 8) {
            if let reason = segment?.primaryReason {
                Label(reason.badgeTitle, systemImage: reason.iconName)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(accentCoral.opacity(0.14), in: Capsule())
                    .foregroundStyle(accentCoral)
            }

            if candidate.clusterID != nil {
                HStack(spacing: 4) {
                    if candidate.isBestInCluster {
                        Text("👑最佳")
                            .fontWeight(.bold)
                    }
                    Text("连拍 \(candidate.clusterIndex)/\(candidate.clusterCount)")
                }
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.blue.opacity(0.14), in: Capsule())
                .foregroundStyle(.blue)
            }

            Spacer()

            Text("\(ByteFormatterHelper.string(from: candidate.allocatedBytes)) ➔ \(ByteFormatterHelper.string(from: candidate.estimatedHighlightBytes)) (-\(candidate.savingsPercentage)%)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.green)
        }
    }

    private func multiSegmentControlRow(candidate: VideoCandidate, safeIdx: Int) -> some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(candidate.segments.enumerated()), id: \.element.id) { idx, seg in
                        HStack(spacing: 4) {
                            Button {
                                activeSegmentIndex = idx
                            } label: {
                                Text("高光\(idx + 1) (\(Int(round(seg.duration)))s)")
                                    .font(.caption.weight(.semibold))
                            }

                            Button {
                                viewModel.toggleSegmentSelected(candidateID: candidate.id, segmentID: seg.id)
                            } label: {
                                Image(systemName: seg.isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.caption)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            safeIdx == idx ? accentCoral.opacity(0.18) : Color(.secondarySystemGroupedBackground),
                            in: Capsule()
                        )
                        .foregroundStyle(safeIdx == idx ? accentCoral : .primary)
                    }
                }
            }

            Toggle(
                isOn: Binding(
                    get: { candidate.mergeSegmentsOnExport },
                    set: { viewModel.setMergeSegmentsMode(candidateID: candidate.id, merge: $0) }
                )
            ) {
                Text(candidate.mergeSegmentsOnExport ? "已开启：合并重编码为 1 条合集短片" : "默认：拆为独立无损短片（0.3秒直切 · 100% 保留 HDR）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .toggleStyle(.switch)
        }
    }

    private var emptyQueueStateView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 52))
                .foregroundStyle(.green)
            Text(viewModel.candidates.isEmpty ? "还没有扫描相册大视频" : "当前筛选下的长视频已全部刷完！")
                .font(.headline)
            if pendingCount > 0 {
                Button {
                    selectedTab = .vault
                } label: {
                    Text("前往待清理池释放空间 (\(pendingCount) 条)")
                        .fontWeight(.bold)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 13)
                        .background(accentCoral, in: Capsule())
                        .foregroundStyle(.white)
                }
            } else if viewModel.candidates.isEmpty {
                Button("去首页开始扫描") {
                    selectedTab = .scan
                }
                .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
