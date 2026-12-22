# 宝宝高光 (BabyHighlight) — iOS 独立付费 App

> **100% 本机离线芯片驱动的婴儿长视频高光提纯与手机空间瘦身工具**  
> 零服务器算力成本 · 0.3 秒无损直切保留杜比视界 HDR · 100% 继承相册拍摄日期与 GPS · 支持删前一键备份原片至 Type-C U 盘

---

## 一、 已实现的核心功能模块

| 模块 | 代码路径 | 说明 |
| :--- | :--- | :--- |
| **本地占盘视频扫描器** | `BabyHighlight/Services/PhotoLibraryScanner.swift` | 100% 使用公开 `PhotoKit` API，自动跳过已卸载至 iCloud 的视频，仅扫描真正在消耗本机闪存的长视频 |
| **婴儿笑声与互动音频检测** | `BabyHighlight/Services/BabyAudioAnalyzer.swift` | 调用 iOS 原生离线 `SoundAnalysis` (`version1`)，秒级定位 `baby_laughter`、`giggling`、咿呀学语等高光音轨 |
| **正脸表情与镜头防抖分析** | `BabyHighlight/Services/BabyVisionAnalyzer.swift` | 硬件关键帧极速抽帧，结合 `Vision` 正脸清晰度、嘴部笑容张开比、肢体互动速度与全局平移防抖惩罚 |
| **多模态融合评分与连拍聚类** | `HighlightScoringEngine.swift` / `BurstClusterService.swift` | 音画共振加权 + 双阈值迟滞平滑 + 前后 `1.5s` 呼吸留白；`FeaturePrint` 场景指纹自动归并同场景连拍并标出 `👑最佳` |
| **无损 HDR 直切与可选合并** | `BabyHighlight/Services/VideoExportService.swift` | **默认拆为独立无损短片**（`AVAssetExportPresetPassthrough` 0.3 秒直切，保留杜比视界 HDR）；同时提供**合并为 1 条短片**开关；完整回填 `creationDate`、`location`、`isFavorite` 及所属相册 |
| **删前 U盘 / 文件冷备份** | `BabyHighlight/Services/ColdBackupExporter.swift` | 支持一键打包待清理原片并通过 `UIDocumentPickerViewController` 导出到手机直插的 Type-C U 盘、NAS 或电脑 |
| **安心清理池 & StoreKit 2 内购** | `CleanupVaultView.swift` / `StoreKitManager.swift` | SwiftData 持久化待清理事务队列，合并**仅弹 1 次系统删除确认框**；内置前 **3 GB** 免费释放额度 + 月卡(¥18)/年卡(¥48)/终身买断(¥68) |

---

## 二、 Windows (写代码) ➔ 2018 MacBook Pro (8GB 内存编译真机) 双机 Git 工作流

### 1. 在当前 Windows 电脑推送到 GitHub 私有库
1. 在 GitHub 上新建一个 **Private（私有）** 空仓库（例如 `BabyHighlight`，**不要**勾选创建 README/.gitignore）。
2. 在 Windows 终端执行：
   ```powershell
   cd C:\Work\BabyHighlight
   git remote add origin https://github.com/<你的用户名>/BabyHighlight.git
   git push -u origin main
   ```

### 2. 在 2018 款 MacBook Pro (8GB 内存) 上拉取与省内存配置
1. 确保系统已升级到 **macOS Sequoia 15.6+**，并从 [Apple Developer Downloads](https://developer.apple.com/download/all/) 下载安装 **Xcode 26.3**。
2. 打开 Mac 终端克隆代码并打开工程：
   ```bash
   git clone https://github.com/<你的用户名>/BabyHighlight.git
   cd BabyHighlight
   open BabyHighlight.xcodeproj
   ```
3. **8GB 内存丝滑保命三步（首次打开 Xcode 必做）**：
   - **关闭所有无关后台软件**（Chrome、微信等），只留 Xcode；
   - **关闭右侧 SwiftUI 预览画布**：在 Xcode 菜单栏点击 `Editor` -> 取消勾选 `Canvas`（快捷键 `Option + Command + Enter`）；
   - **不要选 iOS 模拟器**：直接用数据线插上你的 **iPhone 真机**，在 Xcode 顶栏运行目标中选择你的真机。

### 3. 免费 Apple ID 签名装入真机测试（无需先买 ¥688 开发者账号）
1. 在 Xcode 左侧点击最顶部的蓝色 `BabyHighlight` 工程图标 -> 右侧点击 `Signing & Capabilities`。
2. 勾选 `Automatically manage signing`：
   - 点击 `Team` -> `Add an Account...`，登录你自己的免费 Apple ID 即可。
   - 将 `Bundle Identifier` 改成你专属的唯一后缀（例如 `com.<你的名字拼音>.babyhighlight`），Xcode 会自动生成免费真机证书。
3. 在你 iPhone 上打开 `设置 -> 隐私与安全性 -> 开发者模式` 并开启（首次信任个人证书去 `设置 -> 通用 -> VPN与设备管理` 点信任）。
4. 在 Xcode 按 **`Command + R`**，几秒钟即可装入你的 iPhone 真机直接扫描真实相册视频测试！（工程已绑定本地 `Configuration.storekit`，点内购按钮可直接在真机离线模拟买断测试）。

### 4. 后续在 Windows 用 AI 改功能同步到 Mac
- **Windows 端改完**：`git add . && git commit -m "update" && git push`
- **Mac 端更新重跑**：在 Mac 终端执行 `git pull`，回到 Xcode 按 `Command + R` 即可。
