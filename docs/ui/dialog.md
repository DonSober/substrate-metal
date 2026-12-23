# Dialog and alert dialog

Use `alertDialog` when the person must answer before going on, like deleting. Use `dialog` for a task over
the page. For something beside its trigger, use `popover`.

Source: `Primitives/Popups/Dialog.swift`. The options it shares with every popup: `Behaviors/Popups/PopupModel.swift`.

## Parts

    trigger                  opens it (optional: `api.confirm()` and `api.open()` work without one)
    backdrop                 covers the page; a press on it is an outside press
    content
    ├── title                names the dialog
    ├── description
    └── close (one per key)  a button that closes it

## Example

`draw` is the gallery's `Draw`. `invoices.delete` stands for your own async function.

```swift
// Once, with the page.
let confirmDelete = alertDialog.make(id: "confirmDelete", host: ui.runtime, options: DialogOptions())

// Each frame, between ui.begin and ui.end, after the rest of the page.
var over = draw
over.layer = .overlay
ui.part(confirmDelete.part(\.backdrop), frame: viewport, z: 100) { over.fill($0.frame, SIMD4(0, 0, 0, 0.3)) }
ui.part(confirmDelete.part(\.content), frame: box, z: 100) { look in
  over.fill(look.frame, over.colors.surfaceElevated, radius: 10)
  over.text(confirmDelete.part(\.title), "Delete this invoice?", at: titlePoint)
  // Cancel comes first, so an alert dialog opens with focus on it.
  ui.part(confirmDelete.part(\.close, "cancel", .init(label: "Cancel")), frame: cancelFrame) { over.box($0, "Cancel") }
  ui.part(confirmDelete.part(\.close, "delete", .init(
    label: "Delete", value: DialogApi.confirmed, action: { try await invoices.delete(id) })), frame: deleteFrame) {
    over.box($0, "Delete")
  }
}

// From anywhere on the main actor.
if await confirmDelete.api.confirm() { showDeleted() }
```

## What you'd get wrong

- **Don't copy `modal` from the gallery's `Primitives.swift`.** It stands in for this primitive and lacks its
  actions, dismissal rules and title fallback.
- **A Close part's `action` runs before the dialog closes.** Until it's done the dialog refuses Escape, and if it
  throws, the dialog stays open and `state.failures["delete"]` holds the error. Show it.
- **Don't draw it when it's closed.** `ui.part` skips parts that aren't present, so call it every frame.
- **Refusing to close:** set `isDismissible` to false and ask "Discard changes?" in `onDismissAttempt`.
- **An alert dialog never closes on an outside press.** `closesOnOutsidePress` has no effect on it.
- **State:** `api.isOpen`, `state.pending` (the key whose action is running), `state.failures`.

## Checked by

`PopupTests.testWhichClosesADialogRefuses`, `testAnActionHoldsTheDialogAndConfirmAsksOneQuestionAtATime`,
`testNestedPopupsCloseOneAtATimeAndFocusReturnsThroughThem`.
