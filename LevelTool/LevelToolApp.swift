import SwiftUI
import StoreKit
import UIKit

@main
struct LevelToolApp: App {
    @StateObject private var model = AppModel()
    var body: some Scene { WindowGroup { RootView().environmentObject(model).tint(D.accent) } }
}
struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview
    var body: some View {
        ZStack {
            if model.preparingFirstLaunch {
                D.bg.ignoresSafeArea().overlay { ProgressView() }
            } else if model.firstLaunchPaywall {
                D.bg.ignoresSafeArea()
            } else {
                MeasureView()
            }
        }
            .background(PremiumSampleAlertHost(model: model, feature: model.samplePrompt).frame(width: 0, height: 0))
            .sheet(item: $model.sheet) { sheet in
                NavigationStack {
                    sheetContent(sheet)
                        .toolbar {
                            if sheet != .paywall {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button(L.t("完成")) { model.dismissSheet() }.accessibilityIdentifier("sheet.done")
                                }
                            }
                        }
                        .navigationDestination(isPresented: $model.sheetPaywall) {
                            PaywallView { model.sheetPaywall = false }
                                .navigationBarBackButtonHidden()
                        }
                }.environmentObject(model).tint(D.accent)
            }
            .onAppear { model.active(true) }
            .onDisappear { model.active(false) }
            .onChange(of: scenePhase) { _, next in model.active(next == .active) }
            .onChange(of: model.sheet) { _, _ in model.active(scenePhase == .active) }
            .onChange(of: model.sheetPaywall) { _, _ in model.active(scenePhase == .active) }
            .onChange(of: model.preparingFirstLaunch) { _, _ in model.active(scenePhase == .active) }
            .onChange(of: model.sheet == nil && model.firstLaunchPaywall) { _, dismissed in
                if dismissed { model.dismissSheet() }
            }
            .reviewAfterCoreAction(when: model.reviewLocked) { requestReview() }
            .task(id: model.reviewLocked && model.reviewSignal > 0 && scenePhase == .active) {
                guard model.reviewLocked, model.reviewSignal > 0, scenePhase == .active else { return }
                do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                guard !Task.isCancelled, model.reviewLocked else { return }
                model.requestMilestoneReview { requestReview() }
            }
            .gesture(DragGesture(minimumDistance: 65).onEnded { value in
                guard !model.preparingFirstLaunch, model.sheet == nil,
                      abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                let modes = MeasureMode.allCases, i = modes.firstIndex(of: model.mode) ?? 0
                let next = i + (value.translation.width < 0 ? 1 : -1)
                if modes.indices.contains(next) { model.selectMode(modes[next]) }
            })
            .task { await model.prepareLaunch() }
    }
    @ViewBuilder private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .settings: SettingsView()
        case .calibration: CalibrationView()
        case .hanging: HangingView()
        case .leveling: LevelingView()
        case .records: RecordsView()
        case .share: ShareView()
        case .invite: ShareView(invite: true)
        case .paywall:
            if !Launch.isFree { PaywallView { model.dismissSheet() } }
        case .importCode: ImportView()
        }
    }
}

private struct PremiumSampleAlertHost: UIViewControllerRepresentable {
    let model: AppModel
    let feature: PremiumFeature?

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.update(model: model, feature: feature)
    }

    final class Controller: UIViewController {
        private weak var model: AppModel?
        private weak var alert: UIAlertController?
        private var requestedFeature: PremiumFeature?

        func update(model: AppModel, feature: PremiumFeature?) {
            self.model = model
            guard requestedFeature != feature else { return }
            requestedFeature = feature
            scheduleUpdate()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            scheduleUpdate()
        }

        private func scheduleUpdate() {
            DispatchQueue.main.async { [weak self] in self?.updateAlert() }
        }

        private func updateAlert() {
            guard let model else { return }
            guard let feature = model.samplePrompt else {
                if let alert, !alert.isBeingDismissed { alert.dismiss(animated: true) }
                return
            }
            guard alert == nil, var presenter = viewIfLoaded?.window?.rootViewController else { return }

            while let presented = presenter.presentedViewController { presenter = presented }
            if let transition = presenter.transitionCoordinator,
               transition.animate(alongsideTransition: nil, completion: { [weak self] _ in self?.scheduleUpdate() }) {
                return
            }
            guard !(presenter is UIAlertController), !presenter.isBeingDismissed else { return }

            let prompt = UIAlertController(title: L.t("高级功能可免费体验 1 次"), message: nil, preferredStyle: .alert)
            prompt.addAction(UIAlertAction(title: L.t("体验这项功能"), style: .default) { [weak self] _ in
                self?.answer(feature, accepted: true)
            })
            prompt.addAction(UIAlertAction(title: L.t("取消"), style: .cancel) { [weak self] _ in
                self?.answer(feature, accepted: false)
            })
            prompt.view.tintColor = UIColor(D.accent)
            alert = prompt
            presenter.present(prompt, animated: true)
        }

        private func answer(_ feature: PremiumFeature, accepted: Bool) {
            alert = nil
            model?.answerSample(feature, accepted: accepted)
        }
    }
}
