import ManagedSettings

final class ShieldActionExtension: ShieldActionDelegate {
  override func handle(
    action: ShieldAction, for application: ApplicationToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    handle(
      action, key: ShieldTargetKind.application.key(for: application),
      completionHandler: completionHandler)
  }

  override func handle(
    action: ShieldAction, for webDomain: WebDomainToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    handle(
      action, key: ShieldTargetKind.website.key(for: webDomain),
      completionHandler: completionHandler)
  }

  override func handle(
    action: ShieldAction, for category: ActivityCategoryToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    handle(
      action, key: ShieldTargetKind.category.key(for: category),
      completionHandler: completionHandler)
  }

  private func handle(
    _ action: ShieldAction, key: String?,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    let service = try? ScreenTimeService()
    if #available(iOS 26.5, *), action == .primaryButtonPressed,
      service?.requestFitnessNavigation(for: key) == true
    {
      completionHandler(.openParentalControlsApp)
      return
    }
    guard action == .secondaryButtonPressed else {
      completionHandler(.close)
      return
    }
    if let service, let key,
      case .exemption(let ids, let categoryKey)? = service.shieldButtons(for: key)
    {
      _ = try? service.beginExemption(
        expectedSessionIDs: ids, shieldKeys: [key, categoryKey].compactMap { $0 })
    }
    completionHandler(.defer)
  }
}
