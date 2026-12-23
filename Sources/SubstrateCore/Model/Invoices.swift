import Foundation

/// The page's invoices, and what the invoice actions do to them. They live in memory: there is no
/// server yet, so sending and reminding record that it happened and reach nobody, and closing the
/// app forgets every change.
public struct Invoices: Sendable {
  private struct Step: Sendable {
    let title: String
    let docs: [Doc]
  }

  public private(set) var docs: [Doc] {
    didSet { byID = Self.index(docs) }
  }
  public private(set) var byID: [String: Doc]
  private var undone: [Step] = []
  private var done: [Step] = []
  private static let undoLimit = 50

  init(_ docs: [Doc]) {
    self.docs = docs
    byID = Self.index(docs)
  }

  private static func index(_ docs: [Doc]) -> [String: Doc] {
    Dictionary(docs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
  }

  /// What Undo and Redo would take back or put back, if anything.
  public var undoTitle: String? { done.last?.title }
  public var redoTitle: String? { undone.last?.title }

  /// Does `action` to those of `ids` it suits. Returns whether anything changed.
  public mutating func perform(_ action: DocAction, _ ids: [String], days: Days) -> Bool {
    let suited = ids.filter { byID[$0].map { DocAction.actions(for: $0).contains(action) } ?? false }
    guard !suited.isEmpty else { return false }
    let wanted = Set(suited)
    var next = docs
    func change(_ edit: (inout Doc) -> Void) {
      for i in next.indices where wanted.contains(next[i].id) { next[i] = next[i].changed(days, edit) }
    }
    func event(_ kind: DocEvent.Kind, by actor: Actor = .me) -> DocEvent { DocEvent(kind: kind, at: .moment(days.now), actor: actor) }
    switch action {
    case .send:
      change {
        $0.status = .unpaid
        $0.issuedAt = days.todayISO
        $0.sentAt = days.todayISO
        $0.events.append(event(.sent))
      }
    case .recordPayment:
      // All that's still owed, received today.
      change {
        $0.payments.append(Payment(at: days.todayISO, amount: $0.openBalance))
        $0.status = .paid
        $0.events.append(event(.paid, by: .client))
      }
    case .remind:
      change {
        $0.lastReminderAt = days.todayISO
        $0.events.append(event(.reminded))
      }
    case .void:
      change {
        $0.status = .void
        $0.events.append(event(.voided))
      }
    case .delete:
      next.removeAll { wanted.contains($0.id) }
    case .duplicate:
      var number = Self.lastNumber(next, days), id = Self.lastID(next)
      next = next.flatMap { doc -> [Doc] in
        guard wanted.contains(doc.id) else { return [doc] }
        number += 1
        id += 1
        return [doc, doc.copy(id: "d\(id)", number: Self.number(number, days), days: days, event: event(.created))]
      }
    case .edit, .download, .copyLink, .copyNumber:
      return false
    }
    done.append(Step(title: action.label(count: suited.count), docs: docs))
    if done.count > Self.undoLimit { done.removeFirst() }
    undone = []
    docs = next
    return true
  }

  /// Takes back the last change. Returns whether there was one.
  public mutating func undo() -> Bool {
    guard let step = done.popLast() else { return false }
    undone.append(Step(title: step.title, docs: docs))
    docs = step.docs
    return true
  }

  /// Puts back the last change undone.
  public mutating func redo() -> Bool {
    guard let step = undone.popLast() else { return false }
    done.append(Step(title: step.title, docs: docs))
    docs = step.docs
    return true
  }

  // MARK: New numbers

  /// "26-0989": the year, then a count within it.
  private static func prefix(_ days: Days) -> String { String(format: "%02d-", days.year(days.today) % 100) }
  private static func number(_ n: Int, _ days: Days) -> String { prefix(days) + String(format: "%04d", n) }

  private static func lastNumber(_ docs: [Doc], _ days: Days) -> Int {
    let prefix = prefix(days)
    return docs.compactMap { $0.number.hasPrefix(prefix) ? Int($0.number.dropFirst(prefix.count)) : nil }.max() ?? 0
  }

  private static func lastID(_ docs: [Doc]) -> Int { docs.compactMap { Int($0.id.dropFirst()) }.max() ?? 0 }
}

extension Doc {
  /// A copy's due date when the original's has passed.
  private static let copyTermDays = 14

  /// This invoice changed by `edit`, with its tone and what its cells say worked out again.
  func changed(_ days: Days, _ edit: (inout Doc) -> Void) -> Doc {
    var doc = self
    edit(&doc)
    doc.derive(days)
    return doc
  }

  /// A new draft of this invoice: same client, amount and items, nothing sent or paid. It keeps the
  /// due date if that's still ahead.
  fileprivate func copy(id: String, number: String, days: Days, event: DocEvent) -> Doc {
    Doc(id: id, clientId: clientId, name: name, number: number, status: .draft, amount: amount, items: items,
        dueAt: dueAt > days.todayISO ? dueAt : days.iso(offset: Self.copyTermDays), events: [event], days: days)
  }
}
