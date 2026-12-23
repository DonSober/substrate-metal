// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/field/field.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, over FieldModel. Controls take the same model in their options.

public struct FieldOptions {
  /// Fixed when the field is made. Give the control the same one.
  public var model: FieldModel
  public var isDisabled = false
  /// True shows the field as invalid now, false never, nil leaves it to the model's rules.
  public var isInvalid: Bool?
  public init(_ model: FieldModel, _ configure: (inout FieldOptions) -> Void = { _ in }) {
    self.model = model
    configure(&self)
  }
}

@MainActor public final class FieldApi {
  public let model: FieldModel

  init(_ context: PrimitiveContext<FieldOptions, FieldModel.State>) {
    let model = context.options.model
    self.model = model
    apply(context.options)
    context.onOptions { [weak self] in self?.apply($0) }
    context.store.update { $0 = model.state }
    context.onDestroy(model.store.subscribe { [weak context, weak model] old, new in
      guard let context, let model else { return }
      context.store.update { $0 = new }
      // VoiceOver doesn't read an error that appears while the person stays where they are. One a
      // submit reveals is read as focus moves to its control.
      if new.errors != old.errors, !new.errors.isEmpty, !model.isRevealing {
        context.host.announce(new.errors.joined(separator: " "))
      }
    })
  }

  private func apply(_ options: FieldOptions) {
    model.setDisabled(options.isDisabled)
    model.setInvalid(options.isInvalid)
  }
}

public struct FieldErrorProps {
  public enum Match: Equatable, Sendable {
    /// Any problem.
    case any
    /// One kind of the rules' problems.
    case kind(FieldProblem.Kind)
    case always, never
  }
  public var match: Match
  public init(_ match: Match = .any) { self.match = match }
}

@MainActor public struct FieldSlots {
  public let root = Slot<FieldModel.State, FieldApi, Void>("root")
  /// Names the control, and a press on it activates the control.
  public let label = Slot<FieldModel.State, FieldApi, Void>(
    "label", role: { _ in .text },
    press: { part, event in part.api.model.activate(event) },
    bind: { part in
      let (model, ref) = (part.api.model, part.ref)
      model.label = ref
      return { if model.label == ref { model.label = nil } }
    })
  public let description = Slot<FieldModel.State, FieldApi, Void>(
    "description", role: { _ in .text },
    bind: { part in
      let (model, ref) = (part.api.model, part.ref)
      model.descriptionPart = ref
      return { if model.descriptionPart == ref { model.descriptionPart = nil } }
    })
  /// A message, there while its problem shows. `state.errors` has the texts.
  public let error = Slot<FieldModel.State, FieldApi, FieldErrorProps>(
    "error", role: { _ in .text },
    present: { part in
      switch part.props.match {
      case .always: true
      case .never: false
      case .any: part.state.shows(nil)
      case .kind(let kind): part.state.shows(kind)
      }
    },
    bind: { part in
      let (model, ref) = (part.api.model, part.ref)
      if model.errorPart == nil { model.errorPart = ref }
      return { if model.errorPart == ref { model.errorPart = nil } }
    })
}

@MainActor public let field = definePrimitive(
  name: "field",
  state: { (options: FieldOptions) in options.model.state },
  api: FieldApi.init, slots: FieldSlots())
