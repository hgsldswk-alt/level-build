import SwiftUI
import StoreKit

struct PaywallView: View {
    @EnvironmentObject var model: AppModel
    let close: () -> Void
    private let purchaseStyle = PrimaryButtonStyle(background: D.color(0x275F47, 0x2B674D))

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                hero
                benefits
                comparison
            }
            .padding(20)
        }
        .background(D.bg)
        .safeAreaInset(edge: .bottom, spacing: 0) { purchasePanel }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: close) {
                    Label(L.t("关闭"), systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly).font(.title2)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("paywall.close")
            }
        }
        .task { await model.loadProducts() }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "level")
                .font(.system(size: 53, weight: .medium))
                .rotationEffect(.degrees(-8))
                .padding(.vertical, 6)
                .accessibilityHidden(true)
            Text(L.t("解锁高级版"))
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("paywall.title")
            Text(L.t("从对齐到留档，一套工具搞定。"))
                .font(.subheadline).foregroundStyle(.white.opacity(0.9))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .foregroundStyle(.white)
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(colors: [Color(red: 0.08, green: 0.25, blue: 0.20), Color(red: 0.23, green: 0.48, blue: 0.37)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "scope").font(.system(size: 146, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.13)).padding(10)
                        .accessibilityHidden(true).allowsHitTesting(false)
                }
        }
        .shadow(color: .black.opacity(0.08), radius: 12, x: 0, y: 4)
    }

    private var benefits: some View {
        VStack(spacing: 14) {
            benefit("取景、挂画与调平", "看着画面对齐，算清钉子和垫脚位置。", "viewfinder", D.accent)
            benefit("语音读数与精细目标", "听读数、设置角度或坡度目标，水平读数细化至 0.05°。", "waveform", D.color(0x306C88, 0x84BED9))
            benefit("完整历史与统计", "不限量保存，按测量模式统计记录。", "chart.bar.xaxis", D.color(0x96621F, 0xDAB477))
            benefit("照片、口令与 CSV 导出", "带上现场照片，分享方案或导出数据。", "square.and.arrow.up", D.color(0xA45C43, 0xE0A18C))
            benefit("简洁的分享图片", "按需隐藏相片读数水印和分享卡品牌栏。", "photo", D.color(0x306C88, 0x84BED9))
        }.card()
    }

    private func benefit(_ title: String, _ detail: String, _ icon: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            PremiumIcon(symbol: icon, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(L.t(title)).font(.headline).foregroundStyle(D.ink)
                Text(L.t(detail)).font(.subheadline).foregroundStyle(D.secondary)
            }
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }

    private var comparison: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text(L.t("功能")).fontWeight(.semibold)
                Text(L.t("免费版")).fontWeight(.semibold)
                Text(L.t("高级版")).fontWeight(.semibold).foregroundStyle(D.accent)
            }
            Divider()
            comparisonRow("基础测量与校准", "包含", "包含")
            comparisonRow("测量记录", "%d 条", "不限数量", limit: Entitlement.freeRecordLimit)
            comparisonRow("测量历史", "近期记录", "完整历史")
            comparisonRow("专业工具", "基础功能", "全部解锁")
        }.font(.caption).foregroundStyle(D.secondary).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func comparisonRow(_ title: String, _ free: String, _ pro: String, limit: Int? = nil) -> some View {
        GridRow {
            Text(L.t(title)).foregroundStyle(D.ink)
            Text(limit.map { L.f(free, $0) } ?? L.t(free))
            Text(L.t(pro)).foregroundStyle(D.accent)
        }
    }

    private var purchasePanel: some View {
        VStack(spacing: 5) {
            if model.entitlement.purchasedPro {
                Label(L.t("功能已解锁"), systemImage: "checkmark.seal.fill")
                    .foregroundStyle(D.accent).font(.headline)
            } else if let product = model.products.first(where: { $0.id == model.proID }) {
                Button { Task { await model.purchasePro() } } label: {
                    VStack(spacing: 2) {
                        Label(L.f("一次买断 %@", product.displayPrice), systemImage: "lock.open")
                        Text(L.t("一次买断 · 永久使用")).font(.caption)
                    }.padding(.vertical, 8)
                }
                .buttonStyle(purchaseStyle)
                .disabled(model.purchasing)
                .accessibilityIdentifier("paywall.buy")
            } else {
                Button { Task { await model.loadProducts() } } label: {
                    Label(L.t("重新加载"), systemImage: "arrow.clockwise").padding(.vertical, 6)
                }
                .buttonStyle(purchaseStyle)
                .disabled(model.loadingProducts)
                .accessibilityIdentifier("paywall.reload")
                Text(L.t("一次买断 · 永久使用")).font(.footnote).foregroundStyle(D.secondary)
            }
            if let message = model.purchaseMessage {
                Text(message).font(.footnote).foregroundStyle(D.secondary).multilineTextAlignment(.center)
            } else if model.loadingProducts {
                ProgressView().accessibilityLabel(L.t("正在加载价格"))
            }
            Text(L.t("无订阅、无广告")).font(.footnote).foregroundStyle(D.secondary)
            HStack(spacing: 10) {
                Button { Task { await model.restorePurchases() } } label: {
                    Text(L.t("恢复购买")).frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("paywall.restore").disabled(model.purchasing)
                if model.firstLaunchPaywall {
                    Spacer(minLength: 0)
                    Button(action: close) {
                        Text(L.t("继续用免费版")).fontWeight(.semibold)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("paywall.continueFree")
                }
            }.font(.subheadline)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .background(D.card)
    }
}

struct PremiumIcon: View {
    let symbol: String
    var color: Color = D.accent

    var body: some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
            .foregroundStyle(color).frame(width: 40, height: 40)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}
