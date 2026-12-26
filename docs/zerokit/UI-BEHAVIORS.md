# What ZeroKitUI ports from UI SDK

From [UI SDK](https://github.com/vercel-labs/ui) at `8485a13`. How it fits together is in [`UI.md`](UI.md).
Paths are under `Sources/ZeroKitUI`; each file's header names the upstream source it came from.

## Behaviors

| UI SDK | Here |
| --- | --- |
| **Focus** | `Behaviors/Focus` |
| `createRovingFocus`, roving scope | `RovingFocus`, `RovingScope` |
| `createGridFocus` | `GridFocus` |
| `spatialMove`, `nearestInDirection` | `SpatialMove.move`, `.nearest` |
| `createFocusRecovery`, `keepFocus` | `FocusRecovery`, `keepFocus` |
| **Text and shortcuts** | `Behaviors/Text`, `Behaviors/Shortcuts` |
| `createTypeahead`, `isTypeaheadKey` | `Typeahead`, `Typeahead.takes` |
| `createInputHistory` | `InputHistory` |
| Token text and its codec | `TokenText`, `TokenCodec` |
| `fuzzyScore`, `matchRanges`, `matchSegments` | the same names |
| `registerShortcut`, `matchesShortcut`, `formatShortcut` | `ShortcutRegistry`, `matchesShortcut`, `formatShortcut` |
| **Selection** | `Behaviors/Selection` |
| `createSelection` | `Selection`, `SelectionMath` |
| `createLasso` | `Lasso` |
| `createCellRange`, `cellRangeMessage`, `cellsToText`, `textToCells` | `CellSelection` and `CellRange`, then the same names |
| **Lists and trees** | `Behaviors/Lists`, `Behaviors/Trees` |
| `createListbox` | `Listbox` |
| `createVirtualizer` | `Virtualizer` |
| `createStickToBottom` | `StickToBottom` |
| `bindScrollPicker` | `ScrollPicker` |
| `createInlineEdit` | `InlineEdit` |
| `createTreeCollection` | `TreeCollection` |
| `treeDataNodes`, `treeFromPaths`, `visibleTreeRows`, `treeCheckedStates`, `toggleTreeChecked` | the same names |
| **Moving and resizing** | `Behaviors/Manipulation` |
| `bindDrag` | `Drag` |
| `bindHold`, `bindRepeat` | `Hold`, `Repeat` |
| `createMove`, `createResize` | `Move`, `Resize` |
| `createArea` | `Area` |
| `createSpans`, `stackSpans`, `isSpanFree` | `Spans`, `Spans.stackSpans`, `Spans.isSpanFree` |
| `createPreview` | `Preview` |
| **Drag and drop** | `Behaviors/DragAndDrop` |
| `createReorder` | `Reorder` |
| `createTreeReorder`, `subtreeEnd` | `TreeReorder`, `TreeReorder.subtreeEnd` |
| `createAutoScroll` | `AutoScroll` |
| `settleDraft` | `DraftSettle` |
| **Canvas** | `Behaviors/Canvas` |
| `createViewport`, `createConnect` | `Viewport`, `Connect` |
| **Gesture math** | `Behaviors/Gestures` |
| `createVelocityTracker` | `VelocityTracker` |
| `projectDistance`, `rubberBand`, `sectorOf` | `GestureMath` |
| `solveSpring` | `GestureSpring` |
| snap points | `SnapPoint` |
| **Popups** | `Behaviors/Popups` |
| `createPopup`, `popupTrigger`, `popupContent` and the other slots | `Popup`, `PopupSlots` |
| `position` | `PopupPlacement` |
| `bindLayer`, `bindPersistentLayer` | `LayerStack` in the kernel, its `persistent` |
| hover delays, safe area, presence | `HoverIntent`, `HoverWarmth`, `SafeArea`, `Presence` |
| **Numbers and forms** | `Behaviors/Numbers`, `Behaviors/Forms` |
| steps, scales, parsing and formatting | `NumberRange`, `NumberScale`, `NumberTrack`, `NumberFormat` |
| gauges | `GaugeReading` |
| toggle control, fields and forms | `ToggleControl`, `FieldModel`, `FormModel` |
| **Changes and preferences** | `Behaviors/Changes`, the kernel |
| `createChange`, `createCommit` | `PrimitiveContext.change`, `.commit` |
| `createUndoStack` | `UndoStack` |
| `createPreference`, `createColorScheme` | `Preference`, `ColorScheme` |
| `createLocalStorage` | `DefaultsStorage` |
| `announce`, `isRTL` | `UIHost.announce`, `.layoutDirection` |

Each `…Message` helper is a static `message` on its behavior (`connectMessage` on `Connect`).

## Primitives

| Folder | Primitives |
| --- | --- |
| `Primitives/Controls` | button, toggle, checkbox, checkboxGroup, switchControl, slider, numberInput, input, otpInput, tokenInput, progress, meter, rating, collapsible, field, pagination, stepper |
| `Primitives/Navigation` | tabs, radioGroup, segmentedControl, toggleGroup, toolbar, accordion |
| `Primitives/Lists` | listbox, tree |
| `Primitives/Manipulation` | resizable |
| `Primitives/Popups` | dialog, alertDialog, popover, tooltip, hoverCard, toast |
| `Primitives/Menus` | menu, contextMenu, menubar |
| `Primitives/Pickers` | select, combobox, command |

## Not ported

- **Components:** autocomplete, avatar, calendar, carousel, color picker, date input, date picker, drawer,
  file input, image cropper, label, navigation menu, password input, scroll area, separator,
  timeline, trigger menu, waterfall. A token input has no trigger menu, drag and drop or tokens that resolve later.
- **Foundations those need:** dates, color conversion, image cropping, files, bottom sheets.
- **Behaviors:** `createSwipeActions` and `createTransfer`. Both were ported and nothing used them, so they were removed:
  their last versions are in this repository's history, at `Behaviors/Manipulation/SwipeActions.swift` and
  `Behaviors/DragAndDrop/Transfer.swift`.
- **Watching changes:** `observe`, `createHistory`, `stageChanges` and the agent bridge.
- **`createController`:** call an instance's `api` directly.
- **Only for the web:** markup and attribute helpers, CSS animation helpers, `live`, `direct` and `selects`,
  find in page, on-screen keyboard and input hints, cookies and session storage, server rendering.
