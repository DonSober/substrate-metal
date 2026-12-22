// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/focus/keep-focus.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A part keeps focus when it is moved, so this only covers one
// that is missing for a render.

import Foundation

/// Keeps focus on a part that's about to be drawn anew, like a card a key press moves to another
/// column. Focuses it once it's rendered, within two frames, if focus was dropped, sits where it
/// can't stay, or fell back to something around the part. Returns a cleanup that calls it off.
@MainActor @discardableResult
public func keepFocus(in host: any UIHost, on part: @escaping @MainActor () -> PartRef?) -> Cleanup {
  var framesLeft = 2
  return host.onFrame { [weak host] _ in
    guard let host else { return false }
    framesLeft -= 1
    if let ref = part(), host.part(ref) != nil, host.focused != ref {
      let isLost = host.focused.map { focused in
        (host.part(focused)?.focusPolicy ?? FocusPolicy.none) == FocusPolicy.none || host.isInside(ref, focused)
      } ?? true
      if isLost { host.focus(ref) }
    }
    return framesLeft > 0
  }
}
