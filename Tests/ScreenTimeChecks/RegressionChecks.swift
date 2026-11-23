import Foundation

enum RegressionChecks {
  @MainActor static func run(_ scenario: String, store: StateStore) async throws {
    let check = Checks.check
    let service = try ScreenTimeService()
    let now = Date()
    let center = DeviceActivityCenter()
    let shield = ManagedSettingsStore(named: .init("daywell.sleep")).shield
    func selection(_ apps: Set<Int>) throws -> Data {
      try JSONEncoder().encode(
        FamilyActivitySelection(includeEntireCategory: false, applicationTokens: apps))
    }
    func period(_ start: TimeInterval, _ end: TimeInterval, morning: Bool = false) throws
      -> LockPeriod
    {
      func clock(_ offset: TimeInterval) throws -> ClockTime {
        let time = now.addingTimeInterval(offset)
        return try ClockTime(
          hour: Calendar.current.component(.hour, from: time),
          minute: Calendar.current.component(.minute, from: time))
      }
      return try LockPeriod(start: clock(start), end: clock(end), morningEnabled: morning)
    }
    _ = try service.refresh()
    switch scenario {
    case "regression-navigation-read-retry":
      let fd = open(
        World.directory.appendingPathComponent("fitness-reader.lock").path,
        O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
      guard fd >= 0, flock(fd, LOCK_EX) == 0 else { throw POSIXError(.EIO) }
      defer { close(fd) }
      try store.requestFitnessNavigation(at: now)
      let release = Task.detached {
        try await Task.sleep(for: .milliseconds(1300))
        _ = flock(fd, LOCK_UN)
      }
      let model = DaywellModel()
      check(
        await model.consumeFitnessNavigation(), "A temporary read error lost the foreground route")
      try await release.value
      check(!(await model.consumeFitnessNavigation()), "Retry delivered the route twice")
    case "regression-morning-allowlist":
      _ = try service.saveSelection(selection([2, 3]))
      _ = try service.saveAlwaysAllowedApplications(JSONEncoder().encode(Set([2])))
      _ = try service.savePeriod(period(7200, 10800, morning: true), verifiedSessionIDs: [])
      let name = DeviceActivityCenter.schedules.keys.first { $0.rawValue.contains(".morning.") }!
      let first = center.events(for: name)
      check(
        first.count == 1 && first.values.first?.applications == [3],
        "A newly whitelisted app still consumes morning usage")
      _ = try service.saveAlwaysAllowedApplications(JSONEncoder().encode(Set([2, 3])))
      check(
        center.events(for: name).isEmpty && center.schedule(for: name) == nil,
        "An empty morning kept an unnecessary system monitor")
    case "regression-shield-handoff":
      let a = try period(-1860, -60)
      let b = try period(-60, 1740)
      let before = now.addingTimeInterval(-125)
      try store.transaction { state in
        state.selectionData = try selection([2])
        state.periods = [a, b]
        state.refresh(at: before, calendar: .current)
        try state.updateSelection(selection([3]), at: before) { _, _ in try selection([2, 3]) }
      }
      let oldIDs = Set(try store.read().blockingSessions(at: before).map(\.id))
      let oldKey = ShieldTargetKind.application.key(for: 2)!
      let sharedKey = ShieldTargetKind.application.key(for: 3)!
      check(
        service.rememberShieldButtons(.exemption(oldIDs), for: [oldKey, sharedKey], at: before),
        "Could not stage the first period's displayed actions")
      _ = try service.refresh()
      check(shield.applications == [3], "Expected the second period to own its own selection")
      ShieldActionExtension().handle(action: .secondaryButtonPressed, for: 2) { _ in }
      check(
        try store.read().activeSessions(at: now).first?.usedCount == 0
          && shield.applications == [3],
        "An old prompt spent a different period's exemption")
      ShieldActionExtension().handle(action: .secondaryButtonPressed, for: 3) { _ in }
      let model = DaywellModel()
      await model.refresh()
      await model.beginExemption(expectedSessionIDs: oldIDs)
      check(
        try store.read().activeSessions(at: now)[0].usedCount == 0,
        "A reused app token or an old in-app dialog spent the new period's quota")
      let ids = Set(try store.read().blockingSessions(at: now).map(\.id))
      check(
        service.rememberShieldButtons(.exemption(ids), for: [sharedKey], at: now),
        "Could not stage current offer")
      ShieldActionExtension().handle(action: .secondaryButtonPressed, for: 3) { _ in }
      check(
        try store.read().activeSessions(at: now)[0].usedCount == 1 && shield.applications == nil,
        "The new period's own button must still work")
    case "regression-morning-old-event":
      let sleep = try period(-7200, -3600, morning: true)
      try store.transaction { state in
        state.periods = [sleep]
        state.selectionData = try selection([2, 3])
        state.refresh(at: now.addingTimeInterval(-5400), calendar: .current)
      }
      let prepared = try service.refresh()
      let window = prepared.pendingMornings(at: now).first!
      let name = DeviceActivityName(window.monitorName)
      let original = center.events(for: name).keys.first!
      _ = try service.saveAlwaysAllowedApplications(JSONEncoder().encode(Set([2])))
      let filtered = center.events(for: name).keys.first!
      check(
        original != filtered,
        "A queued unfiltered usage event can still match after an allowlist update")
      try service.reachMorningLimit(activity: name, event: original)
      check(
        try store.read().blockingSessions(at: now).isEmpty, "Old threshold locked a new selection")
      try service.reachMorningLimit(activity: name, event: filtered)
      check(shield.applications == [3], "The filtered usage event did not shield the eligible app")
    case "regression-fitness-sleep-card":
      let sleep = try period(-1800, 1800)
      _ = try service.saveSelection(selection([2]))
      _ = try service.savePeriod(sleep, verifiedSessionIDs: [])
      _ = try service.updateFitness(initial: FitnessTraining(restEnabled: true)) {
        $0.completeGroup(at: now.addingTimeInterval(-90))
      }
      let model = DaywellModel()
      await model.refresh()
      check(
        model.fitness.restSecondsRemaining(at: model.now) == 0 && !model.canApplyFitnessRestLock,
        "The sleep-owned rest still offers to synchronize a workout lock")
    case "regression-shield-category":
      var selection = FamilyActivitySelection(includeEntireCategory: false)
      selection.categoryTokens = [7]
      _ = try service.saveSelection(JSONEncoder().encode(selection))
      _ = try service.savePeriod(period(-600, 3600), verifiedSessionIDs: [])
      let app = ShieldTargetKind.application.key(for: 2)!
      let category = ShieldTargetKind.category.key(for: 7)!
      let ids = Set(try store.read().blockingSessions(at: now).map(\.id))
      check(
        service.rememberShieldButtons(
          .exemption(ids, categoryKey: category), for: [app, category], at: now),
        "Missing category receipt")
      _ = try service.saveAlwaysAllowedApplications(JSONEncoder().encode(Set([2])))
      ShieldActionExtension().handle(action: .secondaryButtonPressed, for: 2) { _ in }
      check(
        try store.read().blockingSessions(at: now).count == 1,
        "A newly whitelisted app spent a category pass")
      _ = try service.saveAlwaysAllowedApplications(nil)
      ShieldActionExtension().handle(action: .secondaryButtonPressed, for: 2) { _ in }
      check(
        try store.read().activeSessions(at: now).first?.usedCount == 1,
        "A category shield lost its displayed exemption")
    case "regression-fitness-commit", "regression-focus-commit":
      let isWorkout = scenario == "regression-fitness-commit"
      _ = try service.saveSelection(selection([2]))
      let future = try period(7200, 10800)
      _ = try service.savePeriod(future, verifiedSessionIDs: [])
      _ = try service.saveFocusApplication(JSONEncoder().encode(5))
      _ = try service.updateFitness(initial: FitnessTraining()) { $0.setRestEnabled(true) }
      let model = DaywellModel()
      await model.refresh()
      let daily = DeviceActivityName(MonitorPlan.prefix + "period." + future.id.uuidString)
      let schedule = center.schedule(for: daily)!
      center.stopMonitoring([daily])
      var occupied: [DeviceActivityName] = []
      while DeviceActivityCenter.schedules.count < (isWorkout ? 18 : 19) {
        let name = DeviceActivityName("other." + String(occupied.count))
        try center.startMonitoring(name, during: schedule)
        occupied.append(name)
      }
      World.monitorLimit = 20
      if isWorkout {
        let accepted = await model.updateFitness { $0.completeGroup(at: now) }
        check(
          accepted && model.fitness.progress.completedGroups == 1 && model.errorMessage == nil,
          "The user is told to retry a group already counted")
      } else {
        check(
          await model.beginFocus() && model.state.focusSession != nil
            && shield.applicationCategories == .all(except: [5]),
          "The user sees a failure for an active focus round")
      }
      check(
        model.state.monitoringError != nil,
        "Unrelated pending schedule failure should remain visible")
      center.stopMonitoring(occupied)
      await model.refresh()
      check(
        model.state.monitoringError == nil && center.schedule(for: daily) != nil,
        "Pending registration never recovered")
    case "regression-focus-release":
      _ = try service.saveFocusApplication(JSONEncoder().encode(5))
      let id = try service.beginFocus().focusSession!.id
      try store.coordinateMonitoring {
        let result = try? service.endFocus(id: id)
        check(
          result != nil && result?.focusSession == nil && shield.applicationCategories == nil,
          "Ending focus left its universal shield while monitoring was busy")
      }
      _ = try service.refresh()
      check(
        !center.activities.contains { $0.rawValue.contains("focus.end.") },
        "Ended focus retained its timer")
    default: fatalError("Unknown regression scenario")
    }
  }
}
