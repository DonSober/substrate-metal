import CoreGraphics
import Foundation
import simd

/// Agent-native unified 1-call semantic UI primitives.
///
/// Every primitive emits **GPU geometry + hit region + focus ring + Accessibility node** in one call,
/// guaranteeing visuals, clicks, keyboard focus, and VoiceOver can never drift out of sync.
public enum ButtonStyle: Sendable {
    case primary
    case subtle
    case glass
    case pill
    case accent
}

public extension RenderContext {
    /// Unified 1-call button: draws fill/Liquid Glass + optional SF Symbol + label + focus ring + registers HitRegion & AX node.
    @discardableResult
    func button(
        id: String,
        rect: CGRect,
        label: String,
        symbol: String? = nil,
        style: ButtonStyle = .subtle,
        isSelected: Bool = false,
        isHovered: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        role: AXRole = .button,
        accessibilityLabel: String? = nil,
        groupID: String? = nil,
        fontSizePt: CGFloat = 12.5,
        radiusPt: Float? = nil,
        glass: GlassMaterial = .liquidField(frost: 1, tint: SIMD4<Float>(1, 1, 1, 0.08)),
        isNestedGlass: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 10
    ) -> CGRect {
        let radius = radiusPt ?? (style == .pill || style == .glass ? Float(rect.height * 0.5) : 8.0)
        let focusRing = SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.92)
        let borderW: Float = isFocused ? 2.0 : 0.75

        let textColor: SIMD4<Float>
        var textVibrancy: GlyphVibrancy = .none
        let textRole: FontRole = (style == .glass) ? .semibold : .medium
        switch style {
        case .primary:
            let effLight = palette.isLight
            let base = effLight ? SIMD4<Float>(0.09, 0.10, 0.12, 0.96) : SIMD4<Float>(0.96, 0.97, 0.99, 0.96)
            let fill = isHovered ? ZeroKitPalette.shiftOKLabLightness(base, deltaL: effLight ? 0.06 : -0.06) : base
            addRect(rect, radiusPt: radius, fill: fill, border: isFocused ? focusRing : .zero, borderWidthPt: isFocused ? 2.0 : 0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
            textColor = effLight ? SIMD4<Float>(0.98, 0.98, 0.99, 1) : SIMD4<Float>(0.05, 0.06, 0.08, 1)
            

        case .accent:
            let fill = isHovered ? ZeroKitPalette.shiftOKLabLightness(palette.accent, deltaL: 0.05) : palette.accent
            addRect(rect, radiusPt: radius, fill: fill, border: isFocused ? SIMD4<Float>(1, 1, 1, 0.9) : .zero, borderWidthPt: isFocused ? 2.0 : 0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
            textColor = SIMD4<Float>(1, 1, 1, 0.98)
            

        case .glass:
            var material = glass
            if isSelected {
                material.tint = SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, isLightMode ? 0.24 : 0.30)
            } else if isHovered {
                material.tint = SIMD4<Float>(1, 1, 1, max(material.tint.w, isLightMode ? 0.20 : 0.14))
            }
            addLiquidGlass(rect, radiusPt: radius, material: material, raised: isNestedGlass,
                           opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
            if isFocused {
                addRect(rect, radiusPt: radius, fill: .zero, border: focusRing, borderWidthPt: 2,
                        opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
            }
            if isSelected {
                textColor = isLightMode ? SIMD4<Float>(0.0, 0.0, 0.0, 0.92) : SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
            } else {
                let vp = GlyphVibrancy.glassPrimary(isLightMode: isLightMode)
                textColor = vp.color
                textVibrancy = vp.vibrancy
            }

        case .pill, .subtle:
            let baseFill: SIMD4<Float>
            if isSelected {
                baseFill = palette.accentSoft
            } else if isHovered {
                baseFill = isLightMode ? SIMD4<Float>(0.06, 0.07, 0.10, 0.10) : SIMD4<Float>(1, 1, 1, 0.12)
            } else {
                baseFill = palette.surfaceSubtle
            }
            let border = isFocused ? focusRing : (isSelected ? SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.55) : palette.border)
            addRect(rect, radiusPt: radius, fill: baseFill, border: border, borderWidthPt: borderW, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
            textColor = isSelected ? palette.accent : palette.textPrimary
            
        }

        // Measure icon + label for crisp horizontal centering
        let iconW: Float = symbol != nil ? Float(fontSizePt + 3) : 0
        let iconGap: Float = (symbol != nil && !label.isEmpty) ? 5.0 : 0
        let maxTextW = CGFloat(max(8, Float(rect.width) - 16 - iconW - iconGap))
        let fitted = label.isEmpty ? "" : atlas.truncateSingleLine(text: label, role: textRole, sizePt: fontSizePt, maxWidthPt: maxTextW)
        let textW = Float(atlas.measureWidth(text: fitted, role: textRole, sizePt: fontSizePt))
        let totalW = iconW + iconGap + textW
        let startX = Float(rect.minX) + (Float(rect.width) - totalW) * 0.5
        let midY = Float(rect.midY)

        if let sym = symbol {
            drawSymbol(
                sym,
                centerXPt: startX + iconW * 0.5,
                centerYPt: midY,
                pointSize: fontSizePt,
                role: textRole,
                color: textColor,
                opacity: isEnabled ? 1 : 0.5,
                clipPt: clipPt,
                layer: layer,
                vibrancy: textVibrancy
            )
        }
        if !fitted.isEmpty {
            let textY = midY - Float(fontSizePt * 0.62)
            drawText(
                fitted,
                xPt: startX + iconW + iconGap,
                yPt: textY,
                role: textRole,
                sizePt: fontSizePt,
                color: textColor,
                opacity: isEnabled ? 1 : 0.5,
                clipPt: clipPt,
                layer: layer,
                vibrancy: textVibrancy
            )
        }

        registerHit(HitRegion(
            id: id,
            rectPt: rect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: role,
            label: accessibilityLabel ?? (label.isEmpty ? (symbol ?? id) : label),
            value: isSelected ? "selected" : nil,
            groupID: groupID,
            isSelected: isSelected,
            isEnabled: isEnabled
        ))
        return rect
    }

    /// The text selection highlight: the system accent, translucent.
    func textSelectionStyle(isOverlay: Bool = false) -> (fill: SIMD4<Float>, radiusPt: Float, invertSelectedText: Bool) {
        (SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, isLightMode ? 0.24 : 0.34), 3.0, false)
    }

    /// Where `textEditor` puts the text in a field at `rect`: what a point is measured from to find the
    /// character under it.
    static func textEditorTextRect(
        in rect: CGRect,
        multiline: Bool,
        fontSizePt: CGFloat,
        leadingInsetPt: CGFloat = 0,
        trailingInsetPt: CGFloat = 0
    ) -> CGRect {
        let padX: CGFloat = 12
        let padY = multiline ? 10 : CGFloat(max(6, (Float(rect.height) - Float(fontSizePt * 1.35)) * 0.5))
        return CGRect(
            x: rect.minX + padX + leadingInsetPt,
            y: rect.minY + padY,
            width: max(24, rect.width - padX * 2 - leadingInsetPt - trailingInsetPt),
            height: max(18, rect.height - padY * 2)
        )
    }

    /// Unified 1-call pure-Metal TextField / TextArea: renders background, selection highlights,
    /// CJK IME marked-text clauses, wrapped or single-line Retina text, blinking caret, and AX node.
    @discardableResult
    func textEditor(
        id: String,
        rect: CGRect,
        state: TextEditorState,
        placeholder: String,
        role: FontRole = .regular,
        fontSizePt: CGFloat = 13.5,
        multiline: Bool = true,
        isFocused: Bool = false,
        glass: GlassMaterial? = nil,
        glassShadows: [LiquidFieldShadow] = [],
        glassRadiusPt: Float? = nil,
        drawsField: Bool = true,
        axRole: AXRole = .textArea,
        groupID: String? = nil,
        searchHighlightQuery: String? = nil,
        showSolidCaret: Bool? = nil,
        trailingInsetPt: CGFloat = 0,
        leadingInsetPt: CGFloat = 0,
        focusBorderOverride: (color: SIMD4<Float>, widthPt: Float)? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 12,
        nowWallTime: TimeInterval = Date().timeIntervalSinceReferenceDate,
        colors: TextEditorColors = TextEditorColors()
    ) -> TextEditorLayout {
        let innerRect = Self.textEditorTextRect(in: rect, multiline: multiline, fontSizePt: fontSizePt,
                                                leadingInsetPt: leadingInsetPt, trailingInsetPt: trailingInsetPt)
        let effectiveClip = clipPt.map { $0.intersection(innerRect) } ?? innerRect
        let focusBorder = focusBorderOverride?.color
            ?? SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.90)
        let focusWidth = focusBorderOverride?.widthPt

        if !drawsField {
            // The text alone: the caller's own surface is under it.
        } else if let glass {
            let round = Float(rect.height * 0.5)
            let radius = glassRadiusPt.map { min($0, round) } ?? (multiline ? 14 : round)
            addLiquidGlass(rect, radiusPt: radius, material: glass, shadows: glassShadows, clipPt: clipPt, layer: layer)
            if isFocused {
                addRect(rect, radiusPt: radius, fill: .zero, border: focusBorder, borderWidthPt: focusWidth ?? 1.8,
                        clipPt: clipPt, layer: layer)
            }
        } else {
            addRect(
                rect,
                radiusPt: multiline ? 12 : 8,
                fill: palette.surface,
                border: isFocused ? focusBorder : palette.borderStrong,
                borderWidthPt: isFocused ? (focusWidth ?? 1.75) : 0.75,
                clipPt: clipPt,
                layer: layer
            )
        }

        let lh = atlas.lineHeight(role: role, sizePt: fontSizePt, multiplier: 1.42)
        let layout = TextEditorLayout.compute(
            text: state.text,
            atlas: atlas,
            role: role,
            fontSizePt: fontSizePt,
            lineHeightPt: lh,
            maxWidthPt: Float(innerRect.width),
            multiline: multiline
        )

        if state.text.isEmpty {
            drawText(
                placeholder,
                xPt: Float(innerRect.minX),
                yPt: Float(innerRect.minY),
                role: role,
                sizePt: fontSizePt,
                color: colors.placeholder ?? palette.textMuted,
                maxWidthPt: innerRect.width,
                clipPt: effectiveClip,
                layer: layer
            )
        } else {
            // 1a. Live Search Match Highlights (when searchHighlightQuery is non-empty)
            if let q = searchHighlightQuery, !q.isEmpty {
                let ns = state.text as NSString
                let matchFill = SIMD4<Float>(palette.warn.x, palette.warn.y, palette.warn.z, isLightMode ? 0.34 : 0.36)
                var searchLoc = 0
                while searchLoc < ns.length {
                    let found = ns.range(of: q, options: [.caseInsensitive], range: NSRange(location: searchLoc, length: ns.length - searchLoc))
                    if found.location == NSNotFound || found.length == 0 { break }
                    let mLo = found.location
                    let mHi = found.location + found.length
                    for line in layout.lines {
                        let lo = max(line.utf16Range.lowerBound, mLo)
                        let hi = min(line.utf16Range.upperBound, mHi)
                        guard hi > lo else { continue }
                        let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let y = Float(innerRect.minY) + line.yPt - state.scrollY
                        let r = CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: CGFloat(line.heightPt))
                        addRect(r, radiusPt: 3, fill: matchFill, clipPt: effectiveClip, layer: layer)
                    }
                    searchLoc = mHi
                }
            }

            // 1b. Selection highlight rects (historically accurate 1984 InvertRect, 1997 #B3B3DA Lavender, 2001-2014 Blue, 2026 Accent)
            let selStyle = textSelectionStyle(isOverlay: false)
            if !state.selectionUTF16.isEmpty {
                for line in layout.lines {
                    let lo = max(line.utf16Range.lowerBound, state.selectionUTF16.lowerBound)
                    let hi = min(line.utf16Range.upperBound, state.selectionUTF16.upperBound)
                    guard hi > lo else { continue }
                    let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                    let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                    let y = Float(innerRect.minY) + line.yPt - state.scrollY
                    let r = CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: CGFloat(line.heightPt))
                    addRect(r, radiusPt: selStyle.radiusPt, fill: colors.selection ?? selStyle.fill, clipPt: effectiveClip, layer: layer)
                }
            }

            // 2. CJK IME Marked-Text Underlines (active clause thick 2.5pt, inactive clauses thin 1.25pt)
            if let mr = state.markedRangeUTF16 {
                let clauses: [(range: Range<Int>, active: Bool)] = state.markedClauses.isEmpty
                    ? [(mr, true)]
                    : state.markedClauses.map { ((mr.lowerBound + $0.relativeUTF16Range.lowerBound)..<(mr.lowerBound + $0.relativeUTF16Range.upperBound), $0.isActive) }
                for clause in clauses {
                    let cColor = clause.active
                        ? palette.accent
                        : SIMD4<Float>(palette.textSecondary.x, palette.textSecondary.y, palette.textSecondary.z, 0.65)
                    let thick: CGFloat = clause.active ? 2.5 : 1.25
                    for line in layout.lines {
                        let lo = max(line.utf16Range.lowerBound, clause.range.lowerBound)
                        let hi = min(line.utf16Range.upperBound, clause.range.upperBound)
                        guard hi > lo else { continue }
                        let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let y = Float(innerRect.minY) + line.yPt - state.scrollY + line.heightPt - Float(thick)
                        let r = CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: thick)
                        addRect(r, radiusPt: 1, fill: cColor, clipPt: effectiveClip, layer: layer)
                    }
                }
            }

            // 3. Draw visible lines (with authentic 1984 1-bit inverted white glyphs inside selected spans!)
            for line in layout.lines {
                let y = Float(innerRect.minY) + line.yPt - state.scrollY
                if y + line.heightPt < Float(innerRect.minY) - 8 || y > Float(innerRect.maxY) + 8 { continue }
                drawText(
                    line.text,
                    xPt: Float(innerRect.minX) - state.scrollX,
                    yPt: y,
                    role: role,
                    sizePt: fontSizePt,
                    color: colors.text ?? palette.textPrimary,
                    clipPt: effectiveClip,
                    layer: layer
                )
                if selStyle.invertSelectedText && !state.selectionUTF16.isEmpty {
                    let lo = max(line.utf16Range.lowerBound, state.selectionUTF16.lowerBound)
                    let hi = min(line.utf16Range.upperBound, state.selectionUTF16.upperBound)
                    if hi > lo {
                        let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let selClip = effectiveClip.intersection(CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: CGFloat(line.heightPt)))
                        if !selClip.isNull && !selClip.isEmpty {
                            drawText(
                                line.text,
                                xPt: Float(innerRect.minX) - state.scrollX,
                                yPt: y,
                                role: role,
                                sizePt: fontSizePt,
                                color: SIMD4<Float>(1, 1, 1, 1),
                                clipPt: selClip,
                                layer: layer
                            )
                        }
                    }
                }
            }
        }

        // 4. The caret, steady: a focused field shows it while nothing is selected, unless the caller says.
        if isFocused && showSolidCaret ?? state.selectionUTF16.isEmpty {
            let caret = layout.caretPoint(forUTF16: state.caretUTF16, atlas: atlas)
            let cx = Float(innerRect.minX) + caret.xPt - state.scrollX
            let cy = Float(innerRect.minY) + caret.yPt - state.scrollY
            let caretRect = CGRect(x: CGFloat(cx), y: CGFloat(cy + 1), width: 1.75, height: CGFloat(max(12, lh - 3)))
            addRect(caretRect, radiusPt: 0.8, fill: colors.caret ?? palette.accent, clipPt: effectiveClip, layer: layer)
        }

        // 5. Draggable macOS-style overlay scrollbar knob when multiline content overflows
        if multiline && layout.totalHeightPt > Float(innerRect.height) + 4 {
            let track = CGRect(x: rect.maxX - 11, y: rect.minY + 6, width: 7, height: max(20, rect.height - 12))
            scrollbar(
                id: "sb_\(id)",
                trackRect: track,
                contentExtent: layout.totalHeightPt,
                viewportExtent: Float(innerRect.height),
                scrollOffset: state.scrollY,
                isHorizontal: false,
                clipPt: clipPt,
                layer: layer
            )
        }

        registerHit(HitRegion(
            id: id,
            rectPt: rect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: axRole,
            label: placeholder,
            value: state.text,
            groupID: groupID,
            isSelected: isFocused,
            isEnabled: true
        ))
        return layout
    }

    /// Compact pill badge (for status indicators, 0Hz idle, GPU ms, etc.)
    @discardableResult
    func badge(
        text: String,
        xPt: Float,
        yPt: Float,
        color: SIMD4<Float>,
        bgAlpha: Float = 0.16,
        fontSizePt: CGFloat = 11,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) -> Float {
        let tw = Float(atlas.measureWidth(text: text, role: .semibold, sizePt: fontSizePt))
        let w = tw + 14
        let h: Float = Float(fontSizePt) + 9
        let rect = CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(w), height: CGFloat(h))
        addRect(
            rect,
            radiusPt: h * 0.5,
            fill: SIMD4<Float>(color.x, color.y, color.z, bgAlpha),
            border: SIMD4<Float>(color.x, color.y, color.z, 0.35),
            borderWidthPt: 0.6,
            clipPt: clipPt,
            layer: layer
        )
        drawText(text, xPt: xPt + 7, yPt: yPt + 3.5, role: .semibold, sizePt: fontSizePt, color: color, clipPt: clipPt, layer: layer)
        return w
    }

    /// Renders a live frame-time sparkline bar chart directly on GPU (for Metal vs SwiftUI benchmarks).
    func sparkline(
        rect: CGRect,
        samplesMs: [Double],
        budgetMs: Double = 8.33,
        maxScaleMs: Double = 24.0,
        accent: SIMD4<Float>,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        addRect(rect, radiusPt: 8, fill: palette.surfaceSubtle, border: palette.border, borderWidthPt: 0.75, clipPt: clipPt, layer: layer)
        let pad: CGFloat = 6
        let inner = rect.insetBy(dx: pad, dy: pad)
        guard inner.width > 8, inner.height > 8 else { return }

        // 120Hz (8.33ms) reference line
        let budgetFrac = CGFloat(min(1.0, budgetMs / max(1.0, maxScaleMs)))
        let budgetY = inner.maxY - inner.height * budgetFrac
        addRect(
            CGRect(x: inner.minX, y: budgetY, width: inner.width, height: 1),
            fill: SIMD4<Float>(palette.good.x, palette.good.y, palette.good.z, 0.45),
            clipPt: clipPt,
            layer: layer
        )

        guard !samplesMs.isEmpty else { return }
        let count = samplesMs.count
        let barW = max(1.5, (inner.width - CGFloat(count - 1)) / CGFloat(count))
        for (i, ms) in samplesMs.enumerated() {
            let frac = CGFloat(min(1.0, max(0.03, ms / max(1.0, maxScaleMs))))
            let h = inner.height * frac
            let x = inner.minX + CGFloat(i) * (barW + 1.0)
            let y = inner.maxY - h
            let barCol = ms > 16.67 ? palette.danger : (ms > budgetMs ? palette.warn : accent)
            addRect(
                CGRect(x: x, y: y, width: barW, height: h),
                radiusPt: 1.0,
                fill: barCol,
                clipPt: clipPt,
                layer: layer
            )
        }
    }

    /// Draggable macOS-style overlay scrollbar knob handle rendered directly on GPU.
    /// When `id` is supplied, registers `ScrollbarGeometry` on `RenderScene.scrollbars` for 1:1 drag scrubbing.
    func scrollbar(
        id: String? = nil,
        trackRect: CGRect,
        contentExtent: Float,
        viewportExtent: Float,
        scrollOffset: Float,
        isHorizontal: Bool = false,
        isHovered: Bool = false,
        isDragging: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .overlay
    ) {
        let maxOff = contentExtent - viewportExtent
        guard maxOff > 1, contentExtent > 1 else { return }
        let ratio = max(0.05, min(1.0, viewportExtent / contentExtent))
        let frac = max(0, min(1, scrollOffset / maxOff))
        let active = isHovered || isDragging
        let trackFill = isLightMode
            ? SIMD4<Float>(0.08, 0.10, 0.14, active ? 0.10 : 0.04)
            : SIMD4<Float>(1.0, 1.0, 1.0, active ? 0.10 : 0.04)
        let thumbColor: SIMD4<Float>
        if isDragging {
            thumbColor = isLightMode
                ? SIMD4<Float>(0.10, 0.12, 0.18, 0.72)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.72)
        } else if isHovered {
            thumbColor = isLightMode
                ? SIMD4<Float>(0.10, 0.12, 0.18, 0.54)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.52)
        } else {
            thumbColor = isLightMode
                ? SIMD4<Float>(0.10, 0.12, 0.16, 0.36)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.34)
        }

        let thick: CGFloat = active ? 9.0 : 7.0
        let thumbRect: CGRect
        let visualTrack: CGRect
        let hitRect: CGRect
        if isHorizontal {
            visualTrack = CGRect(x: trackRect.minX, y: trackRect.maxY - thick, width: trackRect.width, height: thick)
            let thumbW = max(34, Float(visualTrack.width) * ratio)
            let travel = max(0, Float(visualTrack.width) - thumbW)
            thumbRect = CGRect(x: visualTrack.minX + CGFloat(travel * frac), y: visualTrack.minY, width: CGFloat(thumbW), height: thick)
            hitRect = CGRect(x: visualTrack.minX - 2, y: visualTrack.maxY - 16, width: visualTrack.width + 4, height: 18)
        } else {
            visualTrack = CGRect(x: trackRect.maxX - thick, y: trackRect.minY, width: thick, height: trackRect.height)
            let thumbH = max(34, Float(visualTrack.height) * ratio)
            let travel = max(0, Float(visualTrack.height) - thumbH)
            thumbRect = CGRect(x: visualTrack.minX, y: visualTrack.minY + CGFloat(travel * frac), width: thick, height: CGFloat(thumbH))
            hitRect = CGRect(x: visualTrack.maxX - 16, y: visualTrack.minY - 2, width: 18, height: visualTrack.height + 4)
        }

        addRect(visualTrack, radiusPt: Float(thick * 0.5), fill: trackFill, clipPt: clipPt, layer: layer)
        addRect(thumbRect, radiusPt: Float(thick * 0.5), fill: thumbColor, border: SIMD4<Float>(1, 1, 1, active ? 0.25 : 0.10), borderWidthPt: 0.5, clipPt: clipPt, layer: layer)

        if let id {
            registerScrollbar(ScrollbarGeometry(
                id: id,
                trackRectPt: visualTrack,
                thumbRectPt: thumbRect,
                hitRectPt: hitRect,
                maxOffset: maxOff,
                isHorizontal: isHorizontal
            ))
            registerHit(HitRegion(id: id, rectPt: hitRect, clipRectPt: clipPt, zOrder: 160, role: .button, label: isHorizontal ? "Horizontal Scrollbar" : "Vertical Scrollbar"))
        }
    }
}

/// What a text editor draws its text in. Nil keeps the palette's.
public struct TextEditorColors: Sendable {
    public var text: SIMD4<Float>?
    public var placeholder: SIMD4<Float>?
    public var selection: SIMD4<Float>?
    public var caret: SIMD4<Float>?

    public init(text: SIMD4<Float>? = nil, placeholder: SIMD4<Float>? = nil, selection: SIMD4<Float>? = nil,
                caret: SIMD4<Float>? = nil) {
        self.text = text
        self.placeholder = placeholder
        self.selection = selection
        self.caret = caret
    }
}
