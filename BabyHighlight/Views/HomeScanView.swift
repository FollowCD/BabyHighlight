import SwiftUI
import SwiftData
import Photos

struct HomeScanView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @EnvironmentObject private var storeManager: StoreKitManager
    @Query private var allRecords: [CleanupRecord]

    @Binding var selectedTab: AppTab

    private let accentCoral = Color(red: 1.0, green: 0.42, blue: 0.29)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    privacyBanner
                    storageGaugeCard

                    if viewModel.authStatus == .denied || viewModel.authStatus == .restricted {
                        permissionDeniedCard
                    } else if !viewModel.candidates.isEmpty {
                        quickFilterSection
                    }

                    quotaStatusCard
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("宝宝高光瘦身")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !storeManager.isProUnlocked {
                        Button {
                            viewModel.showPaywall = true
                        } label: {
                            Label("会员版", systemImage: "crown.fill")
                                .font(.footnote.weight(.semibold))
                        }
                    }
                }
            }
        }
    }

    private var privacyBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(.green)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("100% 本机芯片离线识别")
                    .font(.subheadline.weight(.semibold))
                Text("绝不上传宝宝视频到任何云端 · 保留杜比视界 HDR 与原始日期")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var storageGaugeCard: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .stroke(Color.gray.opacity(0.16), lineWidth: 18)
                    .frame(width: 186, height: 186)

                Circle()
                    .trim(from: 0, to: reclaimRatio)
                    .stroke(
                        AngularGradient(
                            colors: [accentCoral, .orange, .green],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 18, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: 186, height: 186)
                    .animation(.easeOut(duration: 0.6), value: reclaimRatio)

                VStack(spacing: 4) {
                    Text("预计可腾出")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(ByteFormatterHelper.string(from: viewModel.totalEstimatedReclaimableBytes))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text("共 \(viewModel.candidates.count) 条大视频")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)

            if viewModel.isScanning {
                VStack(spacing: 8) {
                    ProgressView(
                        value: Double(viewModel.scanProcessedCount),
                        total: Double(max(1, viewModel.scanTotalCount))
                    )
                    Text("正在扫描本机占盘大视频 (\(viewModel.scanProcessedCount)/\(viewModel.scanTotalCount))，自动跳过 iCloud 云端项...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            } else {
                VStack(spacing: 6) {
                    if viewModel.candidates.isEmpty {
                        Text("一键找出占满手机内存的冗长原视频，只留宝宝笑声与精彩瞬间")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else {
                        Text("当前原片共占 \(ByteFormatterHelper.string(from: viewModel.totalScannedBytes)) · 已后台分析 \(viewModel.analyzedCount)/\(viewModel.candidates.count) 条")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Button {
                if viewModel.candidates.isEmpty {
                    Task {
                        await viewModel.requestPermissionAndScan(existingRecords: allRecords)
                    }
                } else {
                    viewModel.filterMode = .all
                    selectedTab = .review
                }
            } label: {
                HStack {
                    Image(systemName: viewModel.candidates.isEmpty ? "magnifyingglass.circle.fill" : "sparkles")
                    Text(viewModel.candidates.isEmpty ? "开始扫描相册大视频" : "开始刷片提纯 (\(viewModel.reviewQueue.count) 条待处理)")
                        .fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(accentCoral, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white)
            }
            .disabled(viewModel.isScanning)

            if !viewModel.candidates.isEmpty && !viewModel.isScanning {
                Button("重新扫描相册") {
                    Task {
                        await viewModel.startLibraryScan(existingRecords: allRecords)
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }

    private var quickFilterSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("快捷专清入口")
                .font(.headline)

            Button {
                viewModel.filterMode = .hugeOnly
                selectedTab = .review
            } label: {
                filterRow(
                    icon: "flame.fill",
                    iconColor: .red,
                    title: "超大原片优先 (>200MB)",
                    subtitle: "共 \(viewModel.hugeCandidatesCount) 条 · 提纯几条就能腾出数 GB 空间"
                )
            }
            .buttonStyle(.plain)

            Button {
                viewModel.filterMode = .burstClusters
                selectedTab = .review
            } label: {
                filterRow(
                    icon: "square.stack.3d.up.fill",
                    iconColor: .blue,
                    title: "同场景连拍组归并",
                    subtitle: "共 \(viewModel.clusters.count) 组连拍 · AI 已自动标出每组最佳高光"
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func filterRow(icon: String, iconColor: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(iconColor)
                .frame(width: 42, height: 42)
                .background(iconColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var permissionDeniedCard: some View {
        VStack(spacing: 10) {
            Text("需要相册读写权限以完成本地高光切片")
                .font(.subheadline.weight(.semibold))
            Text("请前往系统「设置 -> 隐私与安全性 -> 照片」允许“完全访问”。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("打开系统设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.footnote.weight(.semibold))
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var quotaStatusCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                if storeManager.isProUnlocked {
                    Label("已解锁无限空间提纯特权", systemImage: "crown.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                } else {
                    Text("免费提纯释放额度：剩余 \(ByteFormatterHelper.string(from: QuotaManager.shared.remainingFreeBytes)) / 3 GB")
                        .font(.footnote.weight(.semibold))
                }
                Text("累计已为手机腾出 \(ByteFormatterHelper.string(from: QuotaManager.shared.totalFreedBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !storeManager.isProUnlocked {
                Button("升级无限") {
                    viewModel.showPaywall = true
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(accentCoral.opacity(0.14), in: Capsule())
                .foregroundStyle(accentCoral)
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var reclaimRatio: CGFloat {
        guard viewModel.totalScannedBytes > 0 else { return 0.08 }
        let raw = Double(viewModel.totalEstimatedReclaimableBytes) / Double(viewModel.totalScannedBytes)
        return CGFloat(min(0.95, max(0.08, raw)))
    }
}
