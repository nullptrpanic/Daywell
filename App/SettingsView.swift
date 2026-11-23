import DaywellCore
import SwiftUI

private enum DaywellWebsite {
  private static let root = URL(string: "https://nullptrpanic.github.io/Daywell/")!
  static var support: URL {
    Bundle.main.preferredLocalizations.first == "zh-Hans"
      ? root : root.appendingPathComponent("en", isDirectory: true)
  }
  static var privacy: URL { support.appendingPathComponent("privacy.html") }
}

struct GlobalSettingsView: View {
  @EnvironmentObject private var model: DaywellModel
  @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
  #if !DAYWELL_PREVIEW
    @State private var showingExemptionList = false
  #endif

  var body: some View {
    DaywellPage { _, _ in
      VStack(alignment: .leading, spacing: 24) {
        PageHeading(tab: .settings, openSettings: nil)
        VStack(alignment: .leading, spacing: 16) {
          Label("外观", systemImage: "circle.lefthalf.filled").font(.headline)
          Picker("外观模式", selection: $appearance) {
            ForEach(AppAppearance.allCases) { mode in
              Text(mode.title).tag(mode)
            }
          }
          .pickerStyle(.segmented)
          .accessibilityIdentifier("settings.appearance")
        }.daywellCard()
        authorizationCard
        #if !DAYWELL_PREVIEW
          exemptionListCard
        #endif
        VStack(alignment: .leading, spacing: 8) {
          Text(ScreenTimeService.isFreePreview ? String(localized: "Daywell 预览") : "Daywell").font(
            .headline)
          Text(
            ScreenTimeService.isFreePreview
              ? String(localized: "可体验睡眠、聚焦和健身的界面与设置，不会实际锁定应用。配置仅保存在当前预览应用，不会同步到完整版本。不测量实际睡眠。")
              : String(localized: "Daywell 提供睡眠时段锁定、聚焦和健身计数，帮助管理日常节奏。配置仅保存在当前设备，不测量实际睡眠。")
          )
          .font(.footnote).foregroundStyle(DaywellTheme.muted)
          Divider().padding(.top, 8)
          VStack(spacing: 0) {
            Link(destination: DaywellWebsite.privacy) {
              Label("隐私政策", systemImage: "hand.raised")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("settings.privacy")
            Link(destination: DaywellWebsite.support) {
              Label("帮助与反馈", systemImage: "questionmark.circle")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("settings.support")
          }
          .foregroundStyle(DaywellTheme.accent)
        }.daywellCard()
      }
    }
    #if !DAYWELL_PREVIEW
      .sheet(isPresented: $showingExemptionList) {
        ApplicationSelectionView(selection: model.alwaysAllowedSelection, purpose: .alwaysAllowed)
      }
    #endif
  }

  private var authorizationCard: some View {
    let status: String
    let detail: String
    if ScreenTimeService.isFreePreview {
      status = String(localized: "预览版")
      detail = String(localized: "预览版可保存睡眠、聚焦和健身设置，应用圈选与实际锁定需要已授权的完整版真机。")
    } else if ScreenTimeService.isSimulator {
      status = String(localized: "模拟器")
      detail = String(localized: "应用圈选与实际锁定需要在已授权的 iPhone 或 iPad 上使用。")
    } else {
      status = model.isAuthorized ? String(localized: "已授权") : String(localized: "未授权")
      detail =
        model.isAuthorized
        ? String(localized: "睡眠、聚焦和健身共用这项授权。你可以在 iOS 设置中撤销授权。")
        : String(localized: "Daywell 使用屏幕使用时间，为睡眠、聚焦和健身限制应用。点击“继续”查看系统授权请求，你可以选择是否允许。")
    }
    return VStack(alignment: .leading, spacing: 16) {
      HStack {
        Label("屏幕使用时间", systemImage: "checkmark.shield").font(.headline)
        Spacer()
        Text(status).font(.caption.weight(.medium)).foregroundStyle(DaywellTheme.muted)
      }
      Text(detail).font(.footnote).foregroundStyle(DaywellTheme.muted)
      if !ScreenTimeService.isFreePreview && !ScreenTimeService.isSimulator && !model.isAuthorized {
        Button("继续") { Task { await model.authorize() } }
          .buttonStyle(PrimaryButtonStyle())
          .disabled(model.isBusy || model.startupError != nil)
      }
    }.daywellCard()
  }

  #if !DAYWELL_PREVIEW
    private var exemptionListCard: some View {
      let count = model.alwaysAllowedSelection.applicationTokens.count
      return VStack(alignment: .leading, spacing: 12) {
        Label("豁免名单", systemImage: "checkmark.shield").font(.headline)
        Text("名单里的 App 在睡眠、聚焦和健身锁定时仍可使用。请加入电话、信息等需要保留的 App。")
          .font(.footnote).foregroundStyle(DaywellTheme.muted)
        Button(
          count == 0 ? String(localized: "选择要豁免的 App") : String(localized: "已选 \(count) 个 App，修改")
        ) {
          showingExemptionList = true
        }
        .disabled(!model.isAuthorized || model.isBusy || model.startupError != nil)
        .accessibilityIdentifier("settings.alwaysAllowed")
      }.daywellCard()
    }
  #endif
}

struct SettingsView: View {
  let tab: DaywellTab
  @EnvironmentObject private var model: DaywellModel
  @Environment(\.dismiss) private var dismiss
  @State private var count = 2
  @State private var minutes = ExemptionPolicy.defaultDurations

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          if tab == .fitness {
            FitnessSettingsCard()
            FitnessRestSettingsCard()
          }
          if tab == .focus { FocusSettingsCard() }
          if tab == .sleep {
            MorningSettingsCard()
              .disabled(model.isBusy || model.startupError != nil)
            exemptionCard
              .disabled(model.isBusy || model.startupError != nil)
          }
        }.padding(24).frame(maxWidth: 680).frame(maxWidth: .infinity)
      }
      .foregroundStyle(DaywellTheme.text)
      .background(DaywellTheme.background)
      .navigationTitle(tab.settingsTitle)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("完成") { dismiss() }
            .accessibilityIdentifier("settings.done")
            .disabled(tab == .sleep && model.isBusy)
        }
      }
    }
    .interactiveDismissDisabled(tab == .sleep && model.isBusy)
    .onAppear { loadPolicy() }
    .onChange(of: model.state.policy) { _, _ in loadPolicy() }
  }

  private var exemptionCard: some View {
    VStack(alignment: .leading, spacing: 20) {
      Label("临时豁免", systemImage: "hourglass").font(.headline)
      Text("偶尔需要使用，也给自己留一点余地。")
        .font(.subheadline).foregroundStyle(DaywellTheme.muted)
      Stepper(value: $count, in: 0...5) {
        settingValue(title: "每个时段可豁免", value: "\(count) 次")
      }
      ForEach(0..<count, id: \.self) { index in
        Divider()
        Stepper(value: $minutes[index], in: 1...1440) {
          settingValue(title: "第 \(index + 1) 次豁免", value: "\(minutes[index]) 分钟")
        }
        .accessibilityIdentifier("settings.exemption.\(index + 1)")
      }
      Text(
        count == 0
          ? String(localized: "此设置下不提供临时豁免，锁定页不会显示豁免按钮。修改会在后续时段生效。")
          : String(
            localized: "每轮睡眠与随后的清晨模式共用次数，最多 5 次。默认 2 次，时长依次为 10、5、3、2、1 分钟，可分别调整。修改会在后续时段生效。")
      )
      .font(.footnote).foregroundStyle(DaywellTheme.muted)
      if hasChanges {
        Button("保存豁免设置") {
          Task { _ = await model.savePolicy(count: count, durationsMinutes: minutes) }
        }.buttonStyle(PrimaryButtonStyle())
      }
    }.daywellCard()
  }

  private var hasChanges: Bool {
    count != model.state.policy.allowedCount || minutes != model.state.policy.configuredDurations
  }
  private func loadPolicy() {
    count = min(model.state.policy.allowedCount, 5)
    minutes = model.state.policy.configuredDurations
  }
  private func settingValue(title: LocalizedStringKey, value: LocalizedStringKey) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.subheadline)
      Text(value).font(.headline).foregroundStyle(DaywellTheme.accent)
    }.padding(.vertical, 4)
  }
}

private struct MorningSettingsCard: View {
  @EnvironmentObject private var model: DaywellModel
  @State private var usageMinutes = MorningPolicy.standard.usageMinutes
  @State private var lockMinutes = MorningPolicy.standard.lockMinutes

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label("清晨模式", systemImage: "sun.horizon.fill").font(.headline)
      Stepper(value: $usageMinutes, in: 1...1440) {
        settingValue("累计可用时长", minutes: usageMinutes)
      }.accessibilityIdentifier("settings.morning.usage")
      Divider()
      Stepper(value: $lockMinutes, in: 1...1440) {
        settingValue("用满后锁定", minutes: lockMinutes)
      }.accessibilityIdentifier("settings.morning.lock")
      Text("在睡眠时段里开启清晨模式后，使用这些统一设置。累计使用圈选应用，用满后锁定一次。豁免次数与对应睡眠时段共用，时长接着睡眠期间的使用顺序计算。修改从后续睡眠生效。")
        .font(.footnote).foregroundStyle(DaywellTheme.muted)
      #if !DAYWELL_PREVIEW
        if !model.selection.categoryTokens.isEmpty && !model.alwaysAllowedSelection.applicationTokens.isEmpty {
          Text("按类别圈选时，系统会累计整个类别的用时。要精确排除豁免名单，请单独圈选需要计时的 App。")
            .font(.footnote).foregroundStyle(DaywellTheme.muted)
        }
      #endif
      if usageMinutes != model.state.morningPolicy.usageMinutes
        || lockMinutes != model.state.morningPolicy.lockMinutes
      {
        Button("保存清晨设置") {
          Task {
            _ = await model.saveMorningPolicy(usageMinutes: usageMinutes, lockMinutes: lockMinutes)
          }
        }.buttonStyle(PrimaryButtonStyle())
          .accessibilityIdentifier("settings.morning.save")
      }
    }.daywellCard()
      .onAppear { load() }
      .onChange(of: model.state.morningPolicy) { _, _ in load() }
  }

  private func settingValue(_ title: LocalizedStringKey, minutes: Int) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.subheadline)
      Text("\(minutes) 分钟").font(.headline).foregroundStyle(DaywellTheme.accent)
    }
  }

  private func load() {
    usageMinutes = model.state.morningPolicy.usageMinutes
    lockMinutes = model.state.morningPolicy.lockMinutes
  }
}
