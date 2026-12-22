import SwiftUI
import StoreKit

struct PaywallView: View {
    @EnvironmentObject private var storeManager: StoreKitManager
    @Environment(\.dismiss) private var dismiss

    private let accentCoral = Color(red: 1.0, green: 0.42, blue: 0.29)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 8) {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.orange)
                        Text("解锁无限宝宝视频提纯瘦身")
                            .font(.title2.bold())
                        Text("比换 512G 新手机省下 ¥2000，比常年续费云盘更省心")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 10)

                    VStack(alignment: .leading, spacing: 14) {
                        featureItem(icon: "infinity", text: "无限制释放几十上百 GB 手机存储空间")
                        featureItem(icon: "4k.tv.fill", text: "0.3 秒无损直切，100% 保留杜比视界 HDR 与原始日期")
                        featureItem(icon: "square.stack.3d.up.fill", text: "同场景连拍自动聚类，一键挑出宝宝笑声最佳高光")
                        featureItem(icon: "externaldrive.fill.badge.checkmark", text: "支持删前一键导出原片到 Type-C U 盘或电脑冷备份")
                        featureItem(icon: "lock.shield.fill", text: "全程本机离线处理，零云端上传，守护家庭隐私")
                    }
                    .padding(18)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))

                    VStack(spacing: 12) {
                        if storeManager.products.isEmpty {
                            ProgressView("正在读取 App Store 方案...")
                                .padding()
                        } else {
                            ForEach(storeManager.products, id: \.id) { product in
                                productButton(for: product)
                            }
                        }
                    }

                    if let err = storeManager.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button("恢复已有购买") {
                        Task {
                            await storeManager.restorePurchases()
                            if storeManager.isProUnlocked {
                                dismiss()
                            }
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func featureItem(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(accentCoral)
                .frame(width: 24)
            Text(text)
                .font(.subheadline)
            Spacer()
        }
    }

    private func productButton(for product: Product) -> some View {
        let isLifetime = (product.id == StoreKitManager.lifetimeID)

        return Button {
            Task {
                let ok = await storeManager.purchase(product)
                if ok {
                    dismiss()
                }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(product.displayName)
                            .font(.headline)
                        if isLifetime {
                            Text("最划算 · 一次买断")
                                .font(.caption2.bold())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(accentCoral, in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    Text(product.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Text(product.displayPrice)
                    .font(.title3.bold())
                    .foregroundStyle(isLifetime ? accentCoral : .primary)
            }
            .padding(16)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(isLifetime ? accentCoral : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .disabled(storeManager.isLoading)
    }
}
