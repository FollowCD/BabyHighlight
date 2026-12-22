import SwiftUI
import SwiftData

struct CleanupVaultView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.modelContext) private var modelContext

    @Query(
        filter: #Predicate<CleanupRecord> { $0.isOriginalDeleted == false },
        sort: \CleanupRecord.createdAt,
        order: .reverse
    ) private var pendingRecords: [CleanupRecord]

    private let accentCoral = Color(red: 1.0, green: 0.42, blue: 0.29)

    private var totalPendingSavedBytes: Int64 {
        pendingRecords.reduce(0) { $0 + $1.estimatedSavedBytes }
    }

    private var allBackedUp: Bool {
        !pendingRecords.isEmpty && pendingRecords.allSatisfy(\.isBackedUpExternally)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if pendingRecords.isEmpty {
                    emptyVaultView
                } else {
                    List {
                        Section {
                            summaryHeaderCard
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                        }

                        Section {
                            coldBackupCard
                        } header: {
                            Text("删前冷备份（可选 · 插上 Type-C U盘即可导出）")
                        }

                        Section {
                            ForEach(pendingRecords) { record in
                                recordRow(record)
                            }
                        } header: {
                            Text("已生成高光 · 待清理原片 (\(pendingRecords.count) 条)")
                        } footer: {
                            Text("💡 点击下方释放按钮后，冗长原片会移入系统相册「最近删除」保留 30 天兜底；想立刻拿回空间，去系统相册清空「最近删除」即可。")
                                .padding(.top, 4)
                        }
                    }
                    .listStyle(.insetGrouped)

                    bottomCleanupButtonBar
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("安心清理池")
            .sheet(
                isPresented: Binding(
                    get: { viewModel.exportedBackupFolderURL != nil },
                    set: { if !$0 { viewModel.exportedBackupFolderURL = nil } }
                )
            ) {
                if let folderURL = viewModel.exportedBackupFolderURL {
                    FolderDocumentExporter(folderURL: folderURL) { didExport in
                        if didExport {
                            viewModel.markPendingRecordsBackedUp(
                                pendingRecords: pendingRecords,
                                modelContext: modelContext
                            )
                        }
                        viewModel.exportedBackupFolderURL = nil
                    }
                }
            }
        }
    }

    private var summaryHeaderCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("高光短片均已按原拍摄日期存入相册", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.green)
                Spacer()
            }
            Text("待释放 \(ByteFormatterHelper.string(from: totalPendingSavedBytes))")
                .font(.system(size: 30, weight: .bold, design: .rounded))
            Text("包含 \(pendingRecords.count) 条已提纯原视频，合并仅需弹 1 次系统删除确认框")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private var coldBackupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: allBackedUp ? "externaldrive.fill.badge.checkmark" : "externaldrive.badge.plus")
                    .font(.title3)
                    .foregroundStyle(allBackedUp ? .green : .blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(allBackedUp ? "已完成原片外部备份" : "先将原片导出至 U 盘 / 电脑 / 文件 App")
                        .font(.subheadline.weight(.semibold))
                    Text("支持手机直插 Type-C U 盘、NAS 或存储到「文件」后再放心删本机原片")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if viewModel.isPreparingBackup {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(viewModel.backupProgressText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button {
                    Task {
                        await viewModel.exportPendingOriginalsForColdBackup(pendingRecords: pendingRecords)
                    }
                } label: {
                    Text(allBackedUp ? "重新导出原片备份文件夹" : "📦 一键导出这 \(pendingRecords.count) 条原片到外部存储")
                        .font(.footnote.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private func recordRow(_ record: CleanupRecord) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(record.originalCreationDate?.formatted(date: .abbreviated, time: .shortened) ?? "未知拍摄时间")
                    .font(.subheadline.weight(.medium))
                Text("原长 \(ByteFormatterHelper.durationString(seconds: record.originalDuration)) ➔ 提纯 \(Int(round(record.highlightDuration)))秒 (\(record.createdHighlightIDs.count)段)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text("省 \(ByteFormatterHelper.string(from: record.estimatedSavedBytes))")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.green)
                if record.isBackedUpExternally {
                    Text("已备份U盘/文件")
                        .font(.caption2)
                        .foregroundStyle(.blue)
                }
            }
        }
    }

    private var bottomCleanupButtonBar: some View {
        VStack(spacing: 8) {
            Button {
                Task {
                    await viewModel.performBatchDeleteOriginals(
                        pendingRecords: pendingRecords,
                        modelContext: modelContext
                    )
                }
            } label: {
                HStack {
                    Image(systemName: "trash.fill")
                    Text("一键清理原片 · 释放 \(ByteFormatterHelper.string(from: totalPendingSavedBytes))")
                        .fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(accentCoral, in: RoundedRectangle(cornerRadius: 15))
                .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private var emptyVaultView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("待清理池还是空的")
                .font(.headline)
            Text("在「刷片提纯」里确认保留高光后，原视频会暂存在这里统一清理。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            if let lastFreed = viewModel.lastFreedToastBytes {
                Text("🎉 刚刚成功释放了 \(ByteFormatterHelper.string(from: lastFreed))！记得去系统相册清空「最近删除」立即拿回容量。")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.green)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                    .padding(.top, 8)
            }
            Spacer()
        }
    }
}
