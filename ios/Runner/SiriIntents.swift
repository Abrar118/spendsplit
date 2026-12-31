import AppIntents
import Flutter
import Foundation
import UniformTypeIdentifiers

// Siri, Shortcuts and Apple Intelligence actions. This file only collects
// parameters and speaks the reply; the work happens in Dart
// (lib/features/siri/siri_actions.dart) with the app's own repositories.

// MARK: - Bridge to Dart

/// Sends a call to the running app, or to a windowless engine when the app
/// has no UI. Used on the main thread only.
final class SiriBridge {
  static let shared = SiriBridge()

  private var appChannel: FlutterMethodChannel?
  private var appReady = false
  private var engine: FlutterEngine?
  private var engineChannel: FlutterMethodChannel?
  private var engineReady = false
  private var engineCalls = 0

  private static let channelName = "spendsplit/siri"

  func attachApp(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "ready" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.appReady = true
      self?.stopIdleEngine()
      if #available(iOS 17.0, *) {
        SpendSplitShortcuts.updateAppShortcutParameters()
      }
      result(nil)
    }
    appChannel = channel
  }

  @MainActor
  func send(
    _ method: String, _ arguments: [String: Any], needsApp: Bool
  ) async throws -> [String: Any] {
    if needsApp {
      try await wait { self.appReady }
    }
    if appReady, let app = appChannel {
      return try await invoke(app, method, arguments)
    }
    try startEngine()
    engineCalls += 1
    defer {
      engineCalls -= 1
      if appReady { stopIdleEngine() }
    }
    try await wait { self.engineReady }
    guard let headless = engineChannel else { throw SiriError("Open SpendSplit and try again.") }
    return try await invoke(headless, method, arguments)
  }

  @MainActor
  private func invoke(
    _ channel: FlutterMethodChannel, _ method: String, _ arguments: [String: Any]
  ) async throws -> [String: Any] {
    try await withCheckedThrowingContinuation { continuation in
      channel.invokeMethod(method, arguments: arguments) { value in
        if let reply = value as? [String: Any] {
          continuation.resume(returning: reply)
        } else {
          continuation.resume(throwing: SiriError("SpendSplit could not do that. Open the app."))
        }
      }
    }
  }

  private func startEngine() throws {
    if engine != nil { return }
    let newEngine = FlutterEngine(name: "spendsplit-siri", project: nil, allowHeadlessExecution: true)
    guard
      newEngine.run(
        withEntrypoint: "siriMain",
        libraryURI: "package:spendsplit/features/siri/siri_bridge.dart")
    else {
      throw SiriError("Open SpendSplit and try again.")
    }
    let channel = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: newEngine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "ready" { self?.engineReady = true }
      result(nil)
    }
    GeneratedPluginRegistrant.register(with: newEngine)
    // Waiting bank SMS files are imported before balances are read.
    AppDelegate.registerTextChannel(newEngine.binaryMessenger)
    engine = newEngine
    engineChannel = channel
  }

  private func stopIdleEngine() {
    guard engineCalls == 0, let old = engine else { return }
    old.destroyContext()
    engine = nil
    engineChannel = nil
    engineReady = false
  }

  @MainActor
  private func wait(for ready: () -> Bool) async throws {
    for _ in 0..<200 {
      if ready() { return }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    throw SiriError("SpendSplit took too long to start. Try again.")
  }
}

struct SiriError: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

@available(iOS 16.0, *)
extension SiriError: CustomLocalizedStringResourceConvertible {
  var localizedStringResource: LocalizedStringResource { "\(message)" }
}

/// Runs an action. Nil arguments are left out.
@MainActor
private func siriReply(
  _ method: String, _ arguments: [String: Any?] = [:], needsApp: Bool = false
) async throws -> [String: Any] {
  let reply = try await SiriBridge.shared.send(
    method, arguments.compactMapValues { $0 }, needsApp: needsApp)
  guard reply["ok"] as? Bool == true else {
    throw SiriError(reply["message"] as? String ?? "")
  }
  return reply
}

/// Runs an action and returns the sentence to speak.
@MainActor
private func siri(
  _ method: String, _ arguments: [String: Any?] = [:], needsApp: Bool = false
) async throws -> String {
  try await siriReply(method, arguments, needsApp: needsApp)["message"] as? String ?? ""
}

private typealias SiriRow = (id: Int, title: String, subtitle: String)

private func rows(_ reply: [String: Any]) -> [SiriRow] {
  let items = reply["items"] as? [[String: Any]] ?? []
  return items.map {
    (
      id: $0["id"] as? Int ?? 0,
      title: $0["title"] as? String ?? "",
      subtitle: $0["subtitle"] as? String ?? ""
    )
  }
}

@MainActor
private func siriRows(_ method: String, _ query: String = "") async throws -> [SiriRow] {
  rows(try await siriReply(method, ["query": query]))
}

private func dayString(_ date: Date) -> String {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .current
  let parts = calendar.dateComponents([.year, .month, .day], from: date)
  return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

// MARK: - Things Siri can pick from

@available(iOS 17.0, *)
struct CategoryEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Category"
  static var defaultQuery = CategoryQuery()

  let id: Int
  let title: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

@available(iOS 17.0, *)
struct CategoryQuery: EntityStringQuery {
  func entities(for identifiers: [Int]) async throws -> [CategoryEntity] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [CategoryEntity] {
    try await siriRows("listCategories", string).map {
      CategoryEntity(id: $0.id, title: $0.title)
    }
  }

  func suggestedEntities() async throws -> [CategoryEntity] {
    try await entities(matching: "")
  }
}

@available(iOS 17.0, *)
struct DollarCategoryEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Dollar Category"
  static var defaultQuery = DollarCategoryQuery()

  let id: Int
  let title: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

@available(iOS 17.0, *)
struct DollarCategoryQuery: EntityStringQuery {
  func entities(for identifiers: [Int]) async throws -> [DollarCategoryEntity] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [DollarCategoryEntity] {
    try await siriRows("listDollarCategories", string).map {
      DollarCategoryEntity(id: $0.id, title: $0.title)
    }
  }

  func suggestedEntities() async throws -> [DollarCategoryEntity] {
    try await entities(matching: "")
  }
}

@available(iOS 17.0, *)
struct GoalEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Savings Goal"
  static var defaultQuery = GoalQuery()

  let id: Int
  let title: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

@available(iOS 17.0, *)
struct GoalQuery: EntityStringQuery {
  func entities(for identifiers: [Int]) async throws -> [GoalEntity] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [GoalEntity] {
    try await siriRows("listGoals", string).map {
      GoalEntity(id: $0.id, title: $0.title)
    }
  }

  func suggestedEntities() async throws -> [GoalEntity] {
    try await entities(matching: "")
  }
}

@available(iOS 17.0, *)
struct TemplateEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Template"
  static var defaultQuery = TemplateQuery()

  let id: Int
  let title: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

@available(iOS 17.0, *)
struct TemplateQuery: EntityStringQuery {
  func entities(for identifiers: [Int]) async throws -> [TemplateEntity] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [TemplateEntity] {
    try await siriRows("listTemplates", string).map {
      TemplateEntity(id: $0.id, title: $0.title)
    }
  }

  func suggestedEntities() async throws -> [TemplateEntity] {
    try await entities(matching: "")
  }
}

@available(iOS 17.0, *)
struct EntryEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Entry"
  static var defaultQuery = EntryQuery()

  let id: Int
  let title: String
  let subtitle: String

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)")
  }
}

@available(iOS 17.0, *)
struct EntryQuery: EntityStringQuery {
  func entities(for identifiers: [Int]) async throws -> [EntryEntity] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [EntryEntity] {
    try await siriRows("listEntries", string).map {
      EntryEntity(id: $0.id, title: $0.title, subtitle: $0.subtitle)
    }
  }

  func suggestedEntities() async throws -> [EntryEntity] {
    try await entities(matching: "")
  }
}

@available(iOS 17.0, *)
enum IncomeSourceOption: String, AppEnum {
  case salary, freelance, other

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Income Source"
  static var caseDisplayRepresentations: [IncomeSourceOption: DisplayRepresentation] = [
    .salary: "Salary", .freelance: "Freelance", .other: "Other",
  ]
}

@available(iOS 17.0, *)
enum ScreenOption: String, AppEnum {
  case home, history, monthly, graphs, goals, dollarTracker, settings, export

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
  static var caseDisplayRepresentations: [ScreenOption: DisplayRepresentation] = [
    .home: "Home", .history: "History", .monthly: "Monthly", .graphs: "Graphs",
    .goals: "Goals", .dollarTracker: "Dollar Tracker", .settings: "Settings", .export: "Export",
  ]
}

// MARK: - Adding

@available(iOS 17.0, *)
struct AddExpenseIntent: AppIntent {
  static var title: LocalizedStringResource = "Add Expense"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Amount", requestValueDialog: "How much?")
  var amount: Double

  @Parameter(title: "Category", requestValueDialog: "Which category?")
  var category: CategoryEntity

  @Parameter(title: "Note")
  var note: String?

  @Parameter(title: "Date")
  var day: Date?

  static var parameterSummary: some ParameterSummary {
    Summary("Spend \(\.$amount) on \(\.$category)") {
      \.$note
      \.$day
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("addExpense", [
        "amount": amount, "categoryId": category.id, "note": note, "date": day.map(dayString),
      ])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct AddIncomeIntent: AppIntent {
  static var title: LocalizedStringResource = "Add Income"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Amount", requestValueDialog: "How much?")
  var amount: Double

  @Parameter(title: "Source", default: .other)
  var source: IncomeSourceOption

  @Parameter(title: "Note")
  var note: String?

  @Parameter(title: "Date")
  var day: Date?

  static var parameterSummary: some ParameterSummary {
    Summary("Add \(\.$amount) income from \(\.$source)") {
      \.$note
      \.$day
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("addIncome", [
        "amount": amount, "source": source.rawValue, "note": note, "date": day.map(dayString),
      ])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct SaveToSavingsIntent: AppIntent {
  static var title: LocalizedStringResource = "Add to Savings"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Amount", requestValueDialog: "How much?")
  var amount: Double

  @Parameter(title: "Goal")
  var goal: GoalEntity?

  @Parameter(title: "Note")
  var note: String?

  static var parameterSummary: some ParameterSummary {
    Summary("Save \(\.$amount)") {
      \.$goal
      \.$note
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("saveToSavings", ["amount": amount, "goalId": goal?.id, "note": note])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct WithdrawSavingsIntent: AppIntent {
  static var title: LocalizedStringResource = "Withdraw from Savings"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Amount", requestValueDialog: "How much?")
  var amount: Double

  @Parameter(title: "Goal")
  var goal: GoalEntity?

  @Parameter(title: "Note")
  var note: String?

  static var parameterSummary: some ParameterSummary {
    Summary("Withdraw \(\.$amount)") {
      \.$goal
      \.$note
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("withdrawSavings", ["amount": amount, "goalId": goal?.id, "note": note])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct AddDollarExpenseIntent: AppIntent {
  static var title: LocalizedStringResource = "Add Dollar Expense"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Amount in dollars", requestValueDialog: "How many dollars?")
  var amount: Double

  @Parameter(title: "Purpose", requestValueDialog: "What was it for?")
  var purpose: String

  @Parameter(title: "Category")
  var category: DollarCategoryEntity?

  static var parameterSummary: some ParameterSummary {
    Summary("Spend $\(\.$amount) on \(\.$purpose)") {
      \.$category
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("addDollarExpense", ["amount": amount, "purpose": purpose, "categoryId": category?.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct QuickAddIntent: AppIntent {
  static var title: LocalizedStringResource = "Quick Add"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  static var description = IntentDescription(
    "Adds from one sentence, such as \"250 lunch food\" or \"received 50000 salary\".")

  @Parameter(title: "Entry", requestValueDialog: "What should I add?")
  var text: String

  static var parameterSummary: some ParameterSummary {
    Summary("Add \(\.$text)")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("quickAdd", ["text": text])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct LogTemplateIntent: AppIntent {
  static var title: LocalizedStringResource = "Log Template"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Template", requestValueDialog: "Which template?")
  var template: TemplateEntity

  @Parameter(title: "Amount")
  var amount: Double?

  static var parameterSummary: some ParameterSummary {
    Summary("Log \(\.$template)") {
      \.$amount
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("logTemplate", ["id": template.id, "amount": amount])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

// MARK: - Reading

@available(iOS 17.0, *)
struct BalanceIntent: AppIntent {
  static var title: LocalizedStringResource = "Check Balance"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
    let reply = try await siriReply("balance")
    let message = reply["message"] as? String ?? ""
    return .result(
      value: reply["value"] as? Double ?? 0, dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct MonthSummaryIntent: AppIntent {
  static var title: LocalizedStringResource = "This Month"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
    let reply = try await siriReply("monthSummary")
    let message = reply["message"] as? String ?? ""
    return .result(
      value: reply["value"] as? Double ?? 0, dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct DollarRemainingIntent: AppIntent {
  static var title: LocalizedStringResource = "Dollars Left"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
    let reply = try await siriReply("dollarRemaining")
    let message = reply["message"] as? String ?? ""
    return .result(
      value: reply["value"] as? Double ?? 0, dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct GoalProgressIntent: AppIntent {
  static var title: LocalizedStringResource = "Goal Progress"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let message = try await siri("goalProgress")
    return .result(value: message, dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct RecentEntriesIntent: AppIntent {
  static var title: LocalizedStringResource = "Recent Entries"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let message = try await siri("recentEntries")
    return .result(value: message, dialog: IntentDialog(stringLiteral: message))
  }
}

// MARK: - Changing

@available(iOS 17.0, *)
struct DeleteLastEntryIntent: AppIntent {
  static var title: LocalizedStringResource = "Delete Last Entry"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let found = try await siriReply("describeLastEntry")
    let what = found["message"] as? String ?? "your last entry"
    try await requestConfirmation(result: .result(dialog: "Delete \(what)?"))
    // Delete exactly what was read out, even if another entry has arrived.
    let message = try await siri("deleteEntry", ["id": rows(found).first?.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct DeleteEntryIntent: AppIntent {
  static var title: LocalizedStringResource = "Delete Entry"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Entry", requestValueDialog: "Which entry?")
  var entry: EntryEntity

  static var parameterSummary: some ParameterSummary {
    Summary("Delete \(\.$entry)")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    try await requestConfirmation(result: .result(dialog: "Delete \(entry.title)?"))
    let message = try await siri("deleteEntry", ["id": entry.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct EditEntryIntent: AppIntent {
  static var title: LocalizedStringResource = "Edit Entry"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Entry", requestValueDialog: "Which entry?")
  var entry: EntryEntity

  @Parameter(title: "New amount")
  var amount: Double?

  @Parameter(title: "Category")
  var category: CategoryEntity?

  @Parameter(title: "Note")
  var note: String?

  static var parameterSummary: some ParameterSummary {
    Summary("Edit \(\.$entry)") {
      \.$amount
      \.$category
      \.$note
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("editEntry", ["id": entry.id, "amount": amount, "categoryId": category?.id, "note": note])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct CreateGoalIntent: AppIntent {
  static var title: LocalizedStringResource = "Create Goal"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Name", requestValueDialog: "What is the goal?")
  var name: String

  @Parameter(title: "Target amount", requestValueDialog: "How much do you need?")
  var target: Double

  @Parameter(title: "Deadline")
  var day: Date?

  static var parameterSummary: some ParameterSummary {
    Summary("Create goal \(\.$name) for \(\.$target)") {
      \.$day
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("createGoal", ["name": name, "target": target, "date": day.map(dayString)])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct CompleteGoalIntent: AppIntent {
  static var title: LocalizedStringResource = "Complete Goal"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Goal", requestValueDialog: "Which goal?")
  var goal: GoalEntity

  static var parameterSummary: some ParameterSummary {
    Summary("Mark \(\.$goal) complete")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("completeGoal", ["id": goal.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct DeleteGoalIntent: AppIntent {
  static var title: LocalizedStringResource = "Delete Goal"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Goal", requestValueDialog: "Which goal?")
  var goal: GoalEntity

  static var parameterSummary: some ParameterSummary {
    Summary("Delete \(\.$goal)")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    try await requestConfirmation(result: .result(dialog: "Delete the goal \(goal.title)?"))
    let message = try await siri("deleteGoal", ["id": goal.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct SetMonthlyBudgetIntent: AppIntent {
  static var title: LocalizedStringResource = "Set Monthly Budget"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Amount", requestValueDialog: "How much?")
  var amount: Double

  static var parameterSummary: some ParameterSummary {
    Summary("Set monthly budget to \(\.$amount)")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("setMonthlyBudget", ["amount": amount])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct SetCategoryBudgetIntent: AppIntent {
  static var title: LocalizedStringResource = "Set Category Budget"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Category", requestValueDialog: "Which category?")
  var category: CategoryEntity

  @Parameter(title: "Amount", requestValueDialog: "How much? Say zero to remove it.")
  var amount: Double

  static var parameterSummary: some ParameterSummary {
    Summary("Set \(\.$category) budget to \(\.$amount)")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("setCategoryBudget", ["categoryId": category.id, "amount": amount])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct AddCategoryIntent: AppIntent {
  static var title: LocalizedStringResource = "Add Category"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Name", requestValueDialog: "What is the category called?")
  var name: String

  static var parameterSummary: some ParameterSummary {
    Summary("Add category \(\.$name)")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("addCategory", ["name": name])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct SetDollarLimitIntent: AppIntent {
  static var title: LocalizedStringResource = "Set Dollar Limit"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Amount", requestValueDialog: "How much?")
  var amount: Double

  static var parameterSummary: some ParameterSummary {
    Summary("Set the yearly dollar limit to \(\.$amount)")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("setDollarLimit", ["amount": amount])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

// MARK: - Export

/// Returns the data as a file, for a shortcut to save or send wherever the
/// user's own report tool can read it. Card number and SMS text are left out.
@available(iOS 17.0, *)
struct ExportSpendSplitDataIntent: AppIntent {
  static var title: LocalizedStringResource = "Export SpendSplit Data"
  static var description = IntentDescription("Returns your money data as a file.")
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
    let reply = try await siriReply("exportData")
    guard let data = reply["data"] as? String else {
      throw SiriError("SpendSplit could not export. Open the app.")
    }
    return .result(
      value: IntentFile(data: Data(data.utf8), filename: "spendsplit.json", type: .json))
  }
}

// MARK: - Open the app

@available(iOS 17.0, *)
struct OpenScreenIntent: AppIntent {
  static var title: LocalizedStringResource = "Open Screen"
  static var openAppWhenRun: Bool = true

  @Parameter(title: "Screen", requestValueDialog: "Which screen?")
  var screen: ScreenOption

  static var parameterSummary: some ParameterSummary { Summary("Open \(\.$screen)") }

  func perform() async throws -> some IntentResult {
    _ = try await siri("openScreen", ["screen": screen.rawValue], needsApp: true)
    return .result()
  }
}

// MARK: - Phrases Siri knows without any setup (Apple allows ten)

@available(iOS 17.0, *)
struct SpendSplitShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: AddExpenseIntent(),
      phrases: ["Add an expense in \(.applicationName)", "Log an expense in \(.applicationName)"],
      shortTitle: "Add Expense", systemImageName: "minus.circle")
    AppShortcut(
      intent: QuickAddIntent(),
      phrases: ["Quick add in \(.applicationName)", "Add to \(.applicationName)"],
      shortTitle: "Quick Add", systemImageName: "plus.circle")
    AppShortcut(
      intent: BalanceIntent(),
      phrases: ["Check my balance in \(.applicationName)", "What's available in \(.applicationName)"],
      shortTitle: "Balance", systemImageName: "creditcard")
    AppShortcut(
      intent: MonthSummaryIntent(),
      phrases: ["How is this month in \(.applicationName)", "Month summary in \(.applicationName)"],
      shortTitle: "This Month", systemImageName: "calendar")
    AppShortcut(
      intent: AddIncomeIntent(),
      phrases: ["Add income in \(.applicationName)"],
      shortTitle: "Add Income", systemImageName: "arrow.down.circle")
    AppShortcut(
      intent: SaveToSavingsIntent(),
      phrases: ["Add to savings in \(.applicationName)", "Save money in \(.applicationName)"],
      shortTitle: "Save", systemImageName: "banknote")
    AppShortcut(
      intent: WithdrawSavingsIntent(),
      phrases: ["Withdraw savings in \(.applicationName)"],
      shortTitle: "Withdraw", systemImageName: "arrow.up.circle")
    AppShortcut(
      intent: AddDollarExpenseIntent(),
      phrases: ["Add a dollar expense in \(.applicationName)"],
      shortTitle: "Dollar Expense", systemImageName: "dollarsign.circle")
    AppShortcut(
      intent: DeleteLastEntryIntent(),
      phrases: ["Delete my last entry in \(.applicationName)"],
      shortTitle: "Delete Last", systemImageName: "trash")
    AppShortcut(
      intent: OpenScreenIntent(),
      phrases: ["Open \(\.$screen) in \(.applicationName)"],
      shortTitle: "Open Screen", systemImageName: "square.grid.2x2")
  }
}
