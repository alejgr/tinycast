# UI & Design System

The design system for Tinycast's UI, written so an agent restyling or extending it stays consistent
with what's already there. This documents **Tinycast as built** — every rule here maps to code in
`Tinycast/`. `DesignSystem/Theme.swift` is the single design-token source.

Read this before touching any view body, `Theme` value, or the panel chrome.

---

## The look, in one paragraph

Tinycast is a **command palette**: a borderless floating panel whose surface is just the
OS behind-window blur under a 40% black scrim — there is no gray chrome. Everything on that surface is
white at a fixed alpha ramp. The header and bottom bar **float over the list as fully transparent
overlays**; there are no hard-edged bars, strips, or dividers. Rows don't clip under the bars, they
**dissolve**: a scroll-driven gradient mask ghosts them as they pass beneath. Floating controls (the
action pill, the menu circle, popover menus) are **Liquid Glass**.

That paragraph describes **Dark**, which is the design. Light is the same design with the ink
inverted: a white scrim over the same blur, and a black-alpha ramp at matched stops. Nothing about
geometry, type, motion or state changes between them.

Five load-bearing ideas, in priority order:

1. **Surface = scrim over behind-window blur.** No solid backgrounds. Depth comes from the desktop showing through.
2. **One alpha ramp, never grays.** Ink at fixed stops — white over the dark surface, black over the light one.
3. **Floating bars, not chrome.** Header/footer are transparent overlays; the list fills the whole panel.
4. **Edges dissolve, they don't clip.** Scroll-driven mask, no separators between list and bars.
5. **Glass only on floating controls.** The main surface is never glass; pills/menus/circles are.

---

## Non-negotiable invariants

These are the things that quietly break the look if changed. Preserve them unless the task is explicitly to change them.

- **Dark is the baseline and its values are frozen.** Every `Theme.Colors` token resolves per appearance, and its **dark branch is the literal the forced-dark build shipped** — restated, never recomputed. Retune a light branch freely; touch a dark one only when the task is to change Dark. `AppCore.applyAppearance()` is the only place an appearance is assigned, from `AppSettings.appearance`; `.system` assigns `nil` so AppKit follows macOS.
- **New colors go through `Theme.Colors.ramp(dark:light:)`** (an alpha that inverts) or `adaptive(dark:light:)` (two explicit `NSColor`s, for anything that isn't a plain inversion — `panelScrim`, `layoutPreviewGround`). Never a bare `Color.white.opacity(…)` in a view: it disappears in Light.
- **No grays, no opaque fills on the surface.** Reach for `Theme.Colors.*` instead of `.gray`, `NSColor.windowBackground`, etc.
- **Some colors stay fixed in both appearances, on purpose.** The `EdgeDissolve`/`OverflowFade` gradients are **mask luminance, not color** — inverting them breaks the dissolve everywhere. `ExtensionTintColors` and a tinted `IconCache` tile keep white ink, because a saturated tile carries its own contrast. The selected compact shortcut glyph also stays white over its contrasting fill. And `IconCache` cannot use a dynamic `NSColor` at all: it rasterizes off-main, so the surface is carried explicitly and is part of the cache key.
- **An icon is drawn for a surface _and_ a system icon style, and both move under you.** macOS restyles the icons `NSWorkspace` hands out when System Settings → Appearance → **Icon & widget style** changes, so `IconStyleMonitor` and Tinycast's own appearance both call `IconCache.invalidateStyled()`. **The monitor may not invalidate on the notification itself.** AppKit posts `NSWorkspaceIconAppearanceConfigurationDidChange` before IconServices has swapped what `NSWorkspace` vends — measured at 25–120ms behind, jittering run to run — and the images it hands back are live objects macOS restyles in place, so flattening one on the signal freezes the _outgoing_ style into a bitmap nothing ever invalidates again. `IconStyleMonitor` therefore polls `IconCache.styleFingerprint()` until the pixels actually move, and only then invalidates. Waiting also sidesteps the cost: re-flattening every icon the instant a restyle begins forces a cold IconServices regeneration, measured at 160× the settled draw cost. That drops the cached bitmaps, bumps every cache key so an in-flight decode cannot repopulate a stale one, and moves `IconCache.style.generation`. **Any view that draws an icon must key its fetch on that generation** — wrap the view's own key in `IconRequest`, or call `IconCache.observeStyle()` where the icon is resolved synchronously in a `body`. It is reached through `IconCache` rather than injected precisely because icons are drawn in menus, popovers and every list, where a missed injection would be a silent staleness bug.
- **No hard dividers between the list and the bars.** The header and bottom bar are `safeAreaInset` overlays with no background; separation comes from `edgeDissolve()`, nothing else. (One deliberate exception: the vertical hairline between a list and its preview pane, as the clipboard screen draws.)
- **The root clip owns the expanded panel's corner and the window's shape.** `RootPaletteView.body` applies `.background(panelScrim)`, then a `.background` of `Color.clear.glassEffect(.regular, in: Rectangle())` — `.identity` while compact, so the tree never changes — then ends with `.clipShape(RoundedRectangle(26, .continuous))`. Keep the glass square: glass in a rounded shape feathers its own edge, and under a clip of the same curve the corner anti-aliases twice and reads soft (an alpha ramp of 3–8 px at the curve against 2–4 px). Keep the glass _behind_ the scrim rather than wrapping it: given the scrim as its content, the glass keeps its rim brighter above it (107 against 84 on a dark desktop), while a scrim over the glass dims the rim with everything else. The clip is last. AppKit owns only the window; the glass and everything in it are SwiftUI. The clip is what lets macOS read the panel's outline for the system shadow. **Never remove that clip, and never make bare glass the window's content:** with only glass in a borderless window, macOS cannot read a shape and shadows the default window outline instead (rounded top, square bottom), which shows as a pale rectangle and a broken hairline over a light desktop. The shadow and its hairline are the system's, and so is the glass rim, which Liquid Glass lights on the top and bottom edges and fades around the corners; Tinycast draws none of them. Compact uses zero root corner radius and a four-point drawing outset so its native glass shapes own their contours without touching the window boundary.
- **Don't use the native scroll edge effect.** Inside a transparent panel it renders a hard-bounded rectangle. Use `edgeDissolve()`, or a gradient `mask` where a surface owns its own fade — `scrollEdgeEffectStyle` draws a _material_ where a scroll view meets a safe area, so over a surface that already has `panelScrim` and glass it composites to nothing. Tried and rejected on `QuickActionResultView`, with and without `safeAreaBar`. This is a rule about the borderless panels; the Settings window is a titled `NSWindow` whose system titlebar draws the band itself (see "Settings").
- **Test over a light desktop.** Transparency and corner masking bugs only show over bright wallpaper. Dark wallpaper hides them.
- **No `NSAlert` or system popovers.** Every confirmation, failure report, value prompt and transient readout is Tinycast's own SwiftUI surface (see "Dialogs & HUD"). The Settings window is the one exception (see "Settings"). An Aqua alert on an alpha-over-vibrancy app reads as a different product, and its `runModal` run loop keeps Carbon hotkeys firing underneath.
- **Animations follow one switch.** General → Appearance → **Show animations**
  (`AppSettings.animationsEnabled`, on by default) reaches `Motion.isEnabled` through
  `AppCore.applyMotion()`. It is global for the reason `IconCache` is: a missed injection would animate
  silently. Every `NSHostingView` and `NSHostingController` root applies `motionScope()`, which strips
  the animation from every transaction beneath it; a typed host applies it at the end of its view's
  `body`. A `.documentWindow` panel is an `AnimatedPanel` and sets its behaviour with `followMotion()`,
  and an `NSAnimationContext` group takes its duration from `Motion.duration(_:)`. So no animation
  site checks the setting itself, and Reduce Motion keeps trimming movement where it did while
  animations are on. Activity indicators such as spinners and `symbolEffect` loaders
  keep running, because they report work rather than move between states.
- **A dialog has three independent axes; never let one infer another.** The **icon** (`DialogRequest.symbol`, required) is always the _subject's_ own glyph — a command being confirmed uses its `SystemAction.sfSymbol`, so the Restart dialog shows the same icon as the Restart row. Tone never picks an icon. The **tone** (`DialogTone`: `.neutral` / `.success` / `.danger`) tints only that glyph. The **button** takes its color from `DialogAction.Role` (`.standard` white / `.destructive` red / `.cancel` secondary), so a red-glyph security warning can still carry a plain white button — as "Import executable commands?" does.
- **Resolve every glyph through `SymbolImage`, not `Image(systemName:)`.** Some catalog symbols are bundled assets in `Assets.xcassets` (`toggleBluetooth`), and `Image(systemName:)` silently renders nothing for those.
- **↵ runs the primary action, Escape cancels, and Cancel always renders leading** (the left button), matching macOS convention. A button never prints its key cap; a deliberate hover reveals its outlined `KeyCapChip` in a `Tooltip`.
  Native launcher forms save with **⌘↵**; a textarea keeps Return for line breaks.
- **In the palette, a hover label is Tinycast's `tooltip`, never `.help()`**: an AppKit tooltip never appears while the app sits inactive behind the non-activating panel. A Settings window activates the app, so `.help()` shows there and stays the label to use. The tooltip hangs above its control by default; a control in the palette header passes `edge: .bottom`, since above it is off the window, and a label may run to several lines — the chat's attachment pill lists every staged name.
  Native form controls opt into `dismissOnPress` to hide the label until the next hover.
- **A transient readout is a HUD, not a dialog.** `VolumeHUDController`'s box is volume and mute only, since that one needs an actual level and number; every other success or info confirmation goes through `MessageHUDController`'s pill, whose leading glyph _is_ its `DialogTone`. A pill has no subject to name, so the icon rule above does not apply to it — and that mapping stays file-scoped so nothing can reach for it when building a `DialogRequest`. A new HUD means a new presenter, not a second shape bolted onto an existing controller.
- **Glass is for floating controls, with dialogs as the deliberate modal exception.** The action capsule, menu circle and `PopoverMenu` use it inside the palette; dialogs apply one system `.glassEffect(.regular)` to their root surface. Dialog buttons stay matte so their roles remain legible. Both HUDs keep the lighter `panelScrim` → `GlassEffectView()` → `clipShape` recipe.

---

## Tokens

Source: `Tinycast/DesignSystem/Theme.swift`.

`Theme` is the single source of truth. **Never hardcode a spacing/radius/size/color that has a token.**
Add a token rather than a magic number when introducing a new value.

### Interface Size (`InterfaceMetrics`)

`AppSettings.interfaceSize` scales the palette and the surfaces that float with it — the ⌘K menu, the
extension list panel, Quick Actions, dialogs and HUDs. Settings, Onboarding,
Support and About never scale.

`DesignSystem/InterfaceMetrics.swift` stores **only a scale** and derives every value from the `Theme`
literal, so `Theme` stays the one place a number is written down. **In any view a scaled surface can
reach, read `@Environment(\.metrics)` rather than `Theme.Spacing/Radius/Size/Typography`** — the key
defaults to `.standard`, so a shared `DesignSystem/` component renders unscaled in Settings without
being forked. An AppKit site reads `settings.interfaceSize.metrics` where it computes its frame.

A length measured against the **screen** does not scale; a length measured against **our own content**
does. So `hairline`, `paletteTopMarginFraction`, `paletteSnapDistance`, `paletteMinimumVisible`, the
drop-guide dashes, `hudEdgeOffset` and every row _count_ stay on `Theme`, as does every chrome token.

Scaling rounds to whole points, once, at the leaf accessor. A **derived** token composes already
scaled parts (`compactHeight`, `menuRowHeight`) rather than scaling the derived result, so an AppKit
frame can never disagree with the SwiftUI view inside it by a point. `InterfaceSizeTests` pins all of
this, member by member, including that `.standard` is `Theme` verbatim.

### Spacing (`Theme.Spacing`)

`xxs 2` · `xs 4` · `sm 6` · `md 8` · `lg 10` · `xl 12` · `dialogInset 18` · `xxl 20`

`xxs` is the tight gap between adjacent keycap chips (used everywhere keycaps sit side by side).

Row content insets are `md`; list horizontal inset is `md`; the search icon aligns with rows via
`md * 2`; the `xl` gap after it starts the query on the row titles' column.

Section-header rhythm has two dedicated tokens: `sectionHeaderBottom` (header → first row) and
`sectionSpacing` (gap above every header **except the list's first**, which reads as the previous
section's closing padding).

### Radius (`Theme.Radius`)

`panel 26` · `row 10` · `formField 10` · `card 10` · `codeBlock 14` · `dialog 20` · `dialogSymbol 16` · `menuPanel 16` · `menu 6` · `menuRow 10` · `barControl 8` · `thumbnail 6` · `keyCap 6` · `recorderKeyCap 4`

`formField` dresses the native editor fields; it does not change settings controls
or extension forms.

Native editor fields keep the same border ink at focus, thickened to 2pt. Single-line text is centred
by the font's cap height and AppKit's rounded baseline; multiline editors keep their standard top inset.
The Custom Command script textarea uses a monospaced font at the same body size.
Their input menus have a 200pt minimum width and expand to the triggering control's width. Capped
form menus show 20pt more rows than other native menus; their chevrons use `MenuMotion.chevronAnimation`
and follow the palette's open menu, without separate presentation state.

`barControl` dresses the header pop-ups (type filter, AI model), which state a value and drop a menu
the way a native pop-up button does — a rectangle, not a pill.

**The footer action group stays a `Capsule`, and so do the buttons inside it.** It is the primary
action, and the pill is the affordance saying so; squaring it off reads as a toolbar. The capsule
also keeps the pair concentric for free — a capsule's radius is half its height, so the inner
buttons land exactly `Spacing.xs` inside the wrapper without either radius being written down.


`dialog` sits between `menuPanel` and `panel` so a dialog reads as a smaller sibling of the palette, not a second palette.

`menu` is the shared small-control corner (sidebar tiles, About link pills); `menuRow` is the slightly rounder hover highlight behind popover-menu rows.

Always `RoundedRectangle(cornerRadius:, style: .continuous)` — continuous corners everywhere, never `.circular`.

#### Concentric corners

**Where two rounded corners sit adjacent and are seen together, the inner radius is the outer radius
minus the gap between them.** Miss it and the curves stop being parallel: the inner corner reads
tight or slack against the one behind it, which is visible long before anyone can name it.

Inside a menu the rule holds exactly, and `menuRow` exists to keep it holding:

| Outer          | Gap            | Inner        |
| -------------- | -------------- | ------------ |
| `menuPanel 16` | `Spacing.sm 6` | `menuRow 10` |

**Alignment to a control outranks it.** Every palette menu hangs off a button, and its edge lines up
with that button's — `MenuPanel.inset` is `Spacing.md`, which is `bottomBar`'s own horizontal padding,
and the header menus use `Spacing.md * 2` to meet the header button in its wider gutter. The buttons
sit directly under the menus, so a 2pt disagreement there reads as broken padding, while the same 2pt
against the panel's corner reads as almost nothing. Anchor to the control, then let the corner fall
where it does: `panel 26` against an 8pt gap would want `menuPanel 18`, and it stays 16.

**It applies only where corners actually meet.** A list row sits mid-panel with the header above and
the bottom bar below, so it shares no corner with `panel` and has nothing to be concentric with —
`row 10` is chosen for the row's own size and stays on the shared scale. Forcing the rule there would
round every row to 18 for no reason.

If a pair ever does need closing, **move the gap, not the curve** — but only once you have checked
what else is anchored to that gap. A radius is shared by surfaces across several features, a
placement constant is not: `Radius.menuPanel` alone dresses the ⌘K menu, the extensions actions
panel, the shortcut-recorder callout, and `menuRow` is deliberately equal to
`row` so a row pill is one shape everywhere.

### Size (`Theme.Size`)

`panelWidth 750` · `panelHeight 475` · `headerHeight 36` · `headerPadding 10` · `compactHeight 56` · `bottomBarHeight 52` · `textAreaUnit 44` · `barButtonHeight 28` ·
`rowIcon 24` · `resultRowIcon 26` · `keyCap 18` · `recorderKeyCap 16` · `menuButton 36` ·
`clipboardListWidth 290` ·
`menuWidth 276` · `clipboardFilterMenuWidth 200` ·
`menuIcon 20` ·
`settingsSidebar 215` · `settingsRowIcon 20` · `settingsRowButton 24` ·
`dialogCompactWidth 290` ·
`dialogWidth 420` · `dialogButtonHeight 34` · `dialogSymbol 28` · `dialogSymbolContainer 52` ·
`dialogIcon 32` · `hudWidth 200` ·
`hudHeight 100` · `volumeTrackHeight 6` · `volumeReadout 38`

`keyCap` sizes the palette's keycap chips; `recorderKeyCap` (both size and radius) is the intentionally-smaller Settings shortcut-recorder chip.

### Typography (`Theme.Typography`)

System text styles only — **no fixed point sizes in views**. Two named exceptions are explicit:
`searchField` (20pt Regular) and the optical SF Symbol treatment `menuSymbol` (14pt Medium). Use
`rowTitle` (`.body`), `sectionHeader` (`.subheadline.medium`),
`rowTrailing`/`bar`/`menuRow`/`keyCap` etc. as named.

`InterfaceMetrics.Typography` scales a style by rebuilding its `NSFont` **from that font's own
descriptor** at the scaled point size. Never reconstruct one as `.system(size:weight:)` from a
hand-written weight table: on macOS `.headline` is Bold and `.caption2` is Medium, so a table
_lightens_ them the moment the user leaves the default size. `menuSymbol` is the deliberate exception:
it is an explicitly-sized glyph treatment, not a system text style, so scaling preserves Medium.

### Colors (`Theme.Colors`) — the alpha ramp

The **Dark column is the design and is frozen**; each value is the literal the forced-dark build
shipped. Light is the same stop with the ink inverted, and is the only column open to retuning.

| Token             | Dark           | Light          | Use                                               |
| ----------------- | -------------- | -------------- | ------------------------------------------------- |
| `panelScrim`      | black **0.40** | white **0.55** | the panel scrim over the glass                    |
| `selection`       | white 0.10     | black 0.09     | selected row fill (keyboard/active selection)     |
| `rowHover`        | white 0.05     | black 0.045    | mouse-hover fill (always fainter than selection)  |
| `menuHover`       | white 0.10     | black 0.09     | popover-menu row hover                            |
| `separator`       | white 0.10     | black 0.12     | a list↔preview hairline (clipboard)  |
| `controlSurface`  | white 0.10     | black 0.08     | filled keycaps, glyph tiles                       |
| `border`          | white 0.20     | black 0.18     | outlined keycap borders                           |
| `textPrimary`     | white 1.00     | black 1.00     | search text and caret, volume fill and knob       |
| `textSecondary`   | white 0.60     | black 0.60     | secondary labels                                  |
| `textTertiary`    | white 0.40     | black 0.42     | placeholders, trailing kind labels                |
| `menuSymbol`      | white 0.70     | black 0.70     | native popover-menu symbols                       |
| `iconPlaceholder` | white 0.06     | black 0.06     | the empty tile a row paints while an icon decodes |
| `sheen`           | white 0.04     | black 0.04     | the wash behind the Onboarding header             |
| `cardFill`        | white 0.05     | black 0.04     | settings/calc card fill                           |
| `cardStroke`      | white 0.10     | black 0.10     | settings/calc card border + inset dividers        |
| `dropGuide`       | white 0.35     | black 0.35     | the palette's drop guides while dragging          |

`panelScrim` is the ramp's inverse — it darkens the dark surface and lightens the light one — so it
is an `adaptive` pair, not a `ramp`. So is `composerSendInk`, black 0.85 on the dark disc and white
on the light one.
`brand`, `primaryAction`, `destructive`, `success` and `dropGuideArmed` are fixed hues and adapt on
their own.
Beyond these, `.secondary`/`.tertiary` foreground styles are fine for SF Symbols (they resolve against
the environment's appearance). **Selection always beats hover** when a row is both.

An extension's own surfaces live in `ExtensionColors` (`Features/Extensions/UI/`), not here — the
`ramp` mechanism is shared, the values are the feature's. See the Extensions non-negotiable in
[`AGENTS.md`](../AGENTS.md).

---

## Panel structure

Source: `Palette/PalettePanel.swift`, `Palette/RootPaletteView.swift`.

- **`PalettePanel`** is a borderless `NSPanel`: `isOpaque = false`, `backgroundColor = .clear`, `.palette` level (one above `.modalPanel`, so other apps' open panels never cover it), `hasShadow`, and an `AnimatedPanel`, so it opens with `.documentWindow`. It hosts SwiftUI via `NSHostingView`. `PaletteWindowController` centers it slightly above screen center (`+8%`) and dismisses it on `windowDidResignKey`.
- **The results layer fills the whole panel.** The header and bottom bar attach via `.safeAreaInset(edge: .top/.bottom)` as transparent overlays that float _over_ the list. The list underlaps them and dissolves at the edges.
- **Header** (`headerHeight 36`): a back-chevron _or_ mode glyph, then the plain `TextField` (no border/background). Sub-screens (Clipboard, Calculator History) show the back chevron; the launcher shows a magnifying glass. The search icon aligns horizontally with row content, and the query with the row titles.
- **Compact bar** (`compactHeight 56`, a full capsule; the expanded panel keeps `panel 26`): the window itself is bare and the shapes are glass. `CompactBar` draws them behind the header row: a native `.regular` glass `Capsule`, then one round button per enabled configured shortcut (zero to four) — Clipboard History, Search Files and Search Quicklinks by default — so the capsule takes whatever width they leave, and the row is narrowed to match. On every summon the capsule starts at full width and pulls back with an undershoot while each button, parked small inside its end, beads out a beat after the last; its glyph blurs in once the glass has formed. The compact bar lays `panelScrim` over its glass through a mask of the same animated shapes, so it matches the expanded panel's surface; the selected button stays out of the mask, so its tint reads undimmed. Keyboard selection tints the existing glass circle and uses a white monochrome glyph; the system material draws the face and contour together, without an overlaid fill or stroke. Activation runs its command synchronously with animations disabled, so no shortcut shapes animate beneath the expanded panel. Leaving fades the bar whole; it parks again after the window has gone. The glass shapes share one `GlassEffectContainer`, and `Theme.CompactBarMotion` holds every value. With **Show animations** off the bar lands at rest: `motionScope()` strips its springs, and the park wait runs through `Motion.duration(_:)`. The glyphs sit above the container, never inside it, where a morph would smear them — and the header row sits outside it, because a container paints its merged glass over any loose content within. The window keeps its native shadow in both modes so the glass shapes remain distinct against light backgrounds. That shadow follows the window's alpha, and on macOS 26 the glass casts a soft shadow of its own, reaching about 44 points below the bar; left alone, the window would trace it as a hairline ring and, where the window's edge cuts it off, a pale rectangle. So while `Theme.glassCastsShadow` holds, the container is masked to the same animated shapes as the scrim, leaving the window's shadow only the capsule and its buttons to trace, and the bar calls `invalidateShadow()` once its springs settle, because the window cuts its shadow from the shapes it first drew, before the buttons beaded out. Otherwise the container stays unmasked: any mask, even one filling its frame, also clips the contour glass draws past its shape, flattening the bar's ends.
- **Compact keyboard entry:** pressing `↓` in the collapsed launcher expands the results and selects the first row without replacing or defocusing the shared search field.
- **Bottom bar** (`bottomBarHeight 52`): a menu circle on the left, the action group on the right — both floating glass, no bar background. The action group is one glass `Capsule` holding the primary-action pill (label + `↵`) and the Actions toggle (`⌘K`). An extension toast can cover the bottom bar.
- **`BarButton`** is the shared bar control: bare label at rest, a `rowHover` capsule on hover, `barButtonHeight 28`. Set `isSelected` and it fills with `selection` instead, which beats hover. Set `isCompact` for `sm` padding instead of `md`: around a 16-point glyph frame that makes a 28-point square. It carries the footer's two buttons and the clipboard header's type filter, so those hover identically. Hover state lives inside it, so sweeping one never re-renders the palette body.

---

## The edge dissolve

Source: `DesignSystem/Scrolling/EdgeDissolve.swift`.

The signature effect. A scroll-driven `LinearGradient` mask on each list so rows soften as they approach
a floating bar, ghost beneath it, and vanish only at the window edge. Attach with `.edgeDissolve()` on
the `ScrollView`, **before `.thinScrollbar()`** (so the scrollbar overlay stays unmasked).

- Fade bands: top = `headerHeight + headerPadding + 32`, bottom = `bottomBarHeight + 28` — each overshoots its bar into the visible list, so the ramp finishes ~32/28px _past_ the bar rather than cliffing at its edge.
- Alpha floors mid-scroll (not to 0): **top 0.15, bottom 0.25**, eased by how much content is hidden past the edge (`1 − (1 − floor)·clamp(dist/band, 0, 1)`).
- Only masks when the list is scrollable; the edge stop stays transparent so rubber-band bounces still dissolve. A list that fits gets no mask.
- The mask spans the scroll view's **full** frame (`.ignoresSafeArea()`) — otherwise the bars' safe-area insets shift the gradient onto at-rest rows.

**Palette only.** Every one of its call sites is a palette screen, and the bands above are measured
against the palette's bars. A Settings list underlaps nothing, so it uses `.overflowFade()`.

---

## The overflow fade

Source: `DesignSystem/Scrolling/OverflowFade.swift`.

The counterpart for lists with no bars over them. It is a separate type: sharing one modifier would tie such a list to geometry that only means
something under a bar. Attach with `.overflowFade()` on the `ScrollView`, before `.thinScrollbar()`,
or pass `includingTop: true` for a bounded popup whose title and rows scroll together.

- **Bottom by default.** Popups can opt into the top
  edge because their content, including the title, can scroll past it.
- Fade band: **24px** with the original single-stop curve by default; popups opt into the progressive
  top-and-bottom curve and their own 30pt band.
- **No alpha floor.** Each enabled edge eases with how much content is hidden there and clears
  completely once the list rests against it.
- No `.ignoresSafeArea()`: a Settings list carries no bar insets to correct for.

---

## Rows, selection, hover

Source: `Launcher/UI/LauncherList.swift`, `Clipboard/UI/ClipboardView.swift`.

All lists share one row grammar so launcher and clipboard look identical:

- `HStack(spacing: lg)`: leading 26pt icon/thumbnail, title (`.body`, `lineLimit(1)`), optional trailing keycaps/kind label, `Spacer`. Insets: `.horizontal md`, `.vertical sm`.
- **The palette result slot is always `Theme.Size.resultRowIcon`, whatever fills it.** A glyph smaller than an app icon — the uninstall list's 16pt checkbox — is centred _inside_ that 26pt slot rather than sizing the slot to itself. Every list then starts its title at the same x, so switching palette modes doesn't jog the column sideways. The slot doubles as the hit target. Settings keeps the existing 24pt `rowIcon`.
- Clipboard thumbnails use `IconCache.appIconExtent` within that slot; synthetic row symbols use the same app-icon-shaped tile as the launcher.
- Background is a `RoundedRectangle(row, .continuous)` filled by `fill`: **selection → hover → clear**, in that precedence. This `fill` computed property is copy-identical across `AppRow`, `ClipboardRow` and `UninstallRow` — keep them in sync. The launcher's lead cards don't restate it: `.leadCard(selected:)` (`Features/Launcher/UI/LeadCard.swift`) owns their fill and hover, so a card can't answer a selection differently from its siblings.
- **Hover state lives on the row**, not the list, so a mouse sweep repaints only the rows entering/leaving (a list-level hover rebuilds every row per move — don't do that).
- **Hover is armed by pointer movement, not by the pointer's position** (`armedHover`, `Palette/HoverArming.swift`). A palette shown under a resting pointer lights nothing, and keys or a scroll drop the highlight until the pointer moves clear of the slop radius around where it stood — a row must never light up because it _slid under_ a still pointer. Two measured facts the rule rests on: SwiftUI fires hover phases for rows arriving under a stationary pointer, but **not** for a lit row that merely shifts, so `PaletteState.hoverDisarmToken` clears what is already lit; and a wheel gesture ends with a mouse-moved event carrying no displacement, so _event type is not evidence the pointer moved_. `Tests/PaletteNavigationTests.swift` pins both halves.
- **Scroll moves only on keyboard nav/reset**, driven by a `ScrollIntent` (`DesignSystem/Scrolling/ScrollIntent.swift`) — mouse selection targets a visible row and never yanks scroll. `.top` scrolls to the origin anchor that `scrollOriginAnchor()` installs — a zero-height overlay applied to the scrolled content _after_ its padding, so it marks offset 0 without joining the layout and the restored origin is exact (targeting the first row instead leaves the top padding hidden under the header); it is restated when the header's inset settles after mount, which moves the resting offset. A `.follow` that lands on flat index 0 restores the origin instead, so that row's section header comes back into view. A reset lands on the screen's `landingSelection` through `RootPaletteView.land()`: row 0 takes `.top`; a later row takes `.center`, which brings a row the lazy stack has not built in by id, centres it once its frame is measured and then lets go — restated, like `.top`, when the inset settles. One intent state serves every mode — they never coexist.
- **`.follow` is an invariant, not a command** (`scrollFollowsSelection`, `DesignSystem/Scrolling/`). Each list marks its selected row with `selectionFrame(_:)`, and the modifier keeps that row inside the band between the floating bars, re-checking as the geometry and the row's frame settle, then **stops watching the moment the row is inside**. That self-release is what keeps it safe: once a keystroke has landed nothing is observing, so a wheel scroll — or a scrollbar-thumb drag, which `onScrollPhaseChange` cannot see at all — is never pulled back. Two measured facts it rests on: `frame(in: .scrollView)` reports the _inset-excluded_ space, so the band is simply `0…containerSize.height`; and SwiftUI's minimal scroll-to-visible counts the strip behind the bottom bar as visible while its _destination_ math respects the insets. Hence the split — Tinycast decides **whether** to scroll (`SelectionReveal`, pure, pinned by `Tests/ScrollRevealTests.swift`) and SwiftUI performs the move with an explicit `.top`/`.bottom` anchor. Scroll far by hand and the lazy stack drops the selected row, so there is no frame to measure at all: the fallback brings it back by id and the invariant, still standing, re-checks the moment it reports — which is why arrowing after a long mouse scroll lands the selection on screen rather than moving it out of sight. A one-shot `scrollTo` here left the highlight stranded under the pill whenever the target row's layout was not yet known, with nothing looking again until the next key press. **The id passed to `scrollFollowsSelection` must be the lazy container's own `ForEach` identity** — an `.id()` applied inside a row registers only once that row has been realized, which is exactly when scrolling to it is unnecessary, and the fallback that brings a dropped row back by id then has nothing to aim at.
- **Keycaps** use `KeyCapChip`: `.outline` (white-0.20 border) for hotkey hints on rows, `.filled` (white-0.10 fill) for footer shortcuts.
  Symbol legends (🎤 → `mic`) use `Text(Image(systemName:))` to inherit the cap's font. A shortcut
  printed as text goes through `KeyCapChip.inlineText`, never `keycaps.joined()`.

### Section headers

The launcher, Clipboard History and Calculator History render category labels
through one shared **`SectionHeader`** (`.subheadline.medium`, secondary — `Features/Launcher/UI/SectionHeader.swift`).
The launcher shows a single "Results" header over search matches, and per-kind sections
(Favorites / Applications / System Settings / Commands) for the empty query; clipboard/history use
date buckets (Today / Yesterday / …), and the clipboard adds a "Pinned" section above them holding
every pinned entry (filtered searches included).

Spacing lives in `Theme.Spacing`: `sectionHeaderBottom` (header → first row) and `sectionSpacing`
(gap above every header **except the list's first**, which reads as the previous section's closing
padding). Each list passes `isFirst: row.id == <rows>.first?.id` so only the very first row skips the
leading gap. Headers are non-selectable display rows, so selection (keyed by id) is unaffected.

---

## Liquid Glass

Source: `Theme.frosted(in:)`, `DesignSystem/PopoverMenu.swift`.

Glass is normally for floating controls. The dialog root is the one modal-surface exception.

- `View.frosted(in:)` = `glassEffect(.regular.interactive(), in:)` — regular, interactive glass, so it follows the system Liquid Glass (clear ↔ tinted) setting; `.clear` ignores that setting. Used on the action-group capsule and the menu circle. Dialogs intentionally use untinted, non-interactive `.glassEffect(.regular)` on their root instead; HUDs retain the panel recipe (see "Dialogs & HUD"). Retune it in `frosted(in:)`, not per call site.
- **Menus are in-window overlays, not system popovers.** `.contextMenu`/`NSMenu` stall clicks for seconds inside a `LazyVStack` and spill outside the panel. Use `PopoverMenu` anchored to a corner via `.overlay`, inset `menuInset` (8pt) so its own corner isn't clipped by the panel's. A menu hung off a control instead of a corner — the clipboard type filter, `.topTrailing` — insets by that control's own metrics so their edges line up.
- **A menu's `width` is fixed, never intrinsic**, so it can't jitter as its rows change. Every header menu states its own at its `RootPaletteView.menuContent` case — `menuWidth 276`, or a token of its own where that reads too wide (`clipboardFilterMenuWidth`) — so retuning one never moves another. Native footer menus add 30pt without changing those header widths; extension Actions owns its nearby 310pt width inside the feature.
- **`PopoverMenu`** uses `glassEffect(.regular)` with `menuPanel 16` corners and **no hand-tuned shadow** — Tahoe glass carries its own elevation; adding a drop shadow reads heavy and non-native. It clips itself to that shape, as do the extension menus, so the system shadow of the `MenuPanel` that hosts it traces the glass, the same as the palette's root clip. A footer menu raises only its attached bottom corner to the controls' 18-point radius, so the two silhouettes meet exactly.
- Its native search field is a row-height sibling of the scroller, above header menus or below footer menus. It uses an 18pt horizontal inset to align with the visible row glyphs. The top field stays vertically symmetric; the bottom field keeps its 1pt optical lift. Menus omit the adjacent edge dissolve and centre **No Results** in one row when their filtered rows are empty. The 8pt resting list inset belongs to the scroll content, so rows can reach the surface edges without shifting their initial position; hover fills keep the dedicated `menuRow 10` corner.
- `PopoverMenuRow`: leading glyph, label, trailing shortcut glyph and `menuHover` fill on hover. Menus open and close with AppKit's native `.documentWindow` animation, through `AnimatedPanel`.
- The glyph is a `PopoverMenuIcon`: `.symbol` (SF Symbol, `monochrome`, `menuSymbol` — or **red** when `isDestructive`) `.file` (a real app icon via `IconCache`, used by the paste rows to show the paste target) or `.thumbnail` (a picture's own preview, cropped to the slot, used by the chat's staged-file rows). `PopoverMenuItem` keeps a `systemImage:` convenience init, so symbol rows read exactly as before.
- **Every glyph kind shares one square `menuIcon` (20) slot**, which pins one row height. A native SF Symbol uses the dedicated 14pt Medium `menuSymbol` font; file and brand icons keep their own artwork sizing inside the same slot, and a thumbnail fills it.
- Menu rows use the `md` icon→label gap; the fixed slot adds the remaining optical slack.
- **A menu's rows are a `LazyVStack`**, so opening one builds only the rows in view: the model menu runs to hundreds, and laying all of them out took seconds. The viewport's height is worked out from the row count, never measured, so nothing needs the rest. The rows hold no AppKit control, which is what keeps a lazy stack safe here (see Settings lists below).

---

## Dialogs & HUD

Source: `Windows/Dialog/`, `Windows/HUD/`.

Tinycast owns its dialogs; `NSAlert` is never used. `DialogController` is owned by `AppCore` (the
sole owner rule) and is the only presenter outside Settings, so every confirmation looks and behaves
alike.

- **Three independent axes.** The **icon** says _what_, the **tone** says _how serious_, the **button
  role** says _what happens if you click_. None of them derives another — that separation is the
  whole point of the design, and collapsing any two of them back together is a regression.
- **Icon.** `DialogRequest.symbol` is required and is always the subject's own glyph: a system
  command passes its `SystemAction.sfSymbol`, so the Restart dialog shows `arrow.clockwise` and
  Empty Trash shows `trash.slash` — the same glyph as the launcher row the user just activated.
  Custom commands use `terminal`, the backup flows `square.and.arrow.up` / `.down`. Symbols render
  through `SymbolImage` (`DesignSystem/SymbolImage.swift`), never raw `Image(systemName:)`, because some
  catalog symbols are bundled template assets rather than SF Symbols — `toggleBluetooth` ships its
  own artwork since the logo is a SIG trademark, and a raw `Image(systemName:)` draws nothing for it.
- **Tone.** `DialogTone` is `.neutral` (secondary gray), `.success` (green) or `.danger` (red), and
  it tints the leading glyph and nothing else. The dialog tile lifts a neutral glyph to
  `textSecondary` for the same legibility as a key-cap symbol; semantic colours stay unchanged.
  `.neutral` stays gray rather than system blue on purpose, since a hue here should mark a state the
  way the other two do, not decorate an otherwise neutral message. There is no separate
  warning-vs-error case: both read equally severe and were only ever told apart by the icon's shape,
  which the action-derived icon now owns.
  `MessageHUDController.show(message:tone:)` (the pill; see below) takes the same `DialogTone` for its
  status dot, so the pill and the dialogs speak one tint vocabulary even though they render it
  differently. `AppCore` derives a system action's tone from `SystemActionFeedback.isNoOp`, so
  "Trash Emptied" reads `.success` and "Trash Is Already Empty" reads `.neutral`, rather than every
  pill defaulting to the same green dot regardless of whether anything happened.
- **Button role.** `DialogAction.Role` colors the label: a default `.standard` action uses
  `primaryAction`, another `.standard` uses `Color.primary`, `.destructive` uses
  `Theme.Colors.destructive`, and `.cancel` uses `textSecondary`. Because role is independent of tone, a
  red-glyph security warning can carry a plain white button — "Import executable commands?" does,
  since importing a file destroys nothing — and running a shell command the user wrote themselves is
  `.neutral` + `.standard` rather than a red alarm.
- **Surface.** A dialog draws one system `.glassEffect(.regular)` in a
  `RoundedRectangle(panel 26)` behind its content. Confirmations and notices use `dialogCompactWidth 290`, including the
  volume slider; form dialogs use `dialogWidth 420`. `panelScrim` sits between the glass and the content, so the
  dialog keeps the launcher's darker density without losing the system material, and dims the rim with it. `DialogPanel` clips its
  `NSHostingView` layer to the same continuous radius, then lets AppKit draw the native window shadow;
  this avoids both the rectangular outline of an unshaped panel and the hard bounds of a SwiftUI blur.
  The launcher's root gains a `dialogDimming` overlay only when it remains visible behind the panel;
  actions that hide the launcher first do no dimming work. Its fade follows `dialogEnter` / `dialogExit`.
  Matte button fills come from `controlSurface` / `selection`, while a destructive action uses the
  destructive tint. The **volume HUD** and **message pill** keep the non-glass panel recipe.
- **Layout.** Subject glyph in a low-opacity rounded tile, then title (`panelTitle`) + wrapped
  secondary message, optional accessory and full-width actions. Content uses a 22-point inset while
  the actions keep the tighter `dialogInset 18`. One action spans the row; two sit side by side with
  **Cancel rendered leading** only while both labels fit on one line, then `ViewThatFits` stacks them.
  Three or more always stack in the caller's semantic order. `DialogView.visualOrder` reorders only
  horizontal display;
  `onChoose(index)` still dispatches against `DialogRequest.actions`' original order, so a caller
  never has to think about layout position when it builds a request. Every role uses the regular
  callout face; semantic roles change colour, never weight. `dialogButtonHeight 34` is shared by the
  actions and dialog text fields. The fields use the non-pill `row 10` radius.
- **Keys.** `DialogPanel.sendEvent` intercepts Esc and ↵ directly instead of relying on SwiftUI
  `onKeyPress`, so the keys work without anything inside the dialog holding focus. Buttons don't
  print a key cap; after `tooltipDelay` of deliberate hover, `.tooltip(keyCaps:)` fades in the shared
  `Tooltip` tile holding one outlined `KeyCapChip` per key the panel actually handles (`↵`, `esc`,
  or `⌘` `↵`). Only those keys are ever advertised, so a shown cap cannot drift from dialog behavior.
  **↵ runs the dialog's primary action; Escape cancels**, on every dialog including destructive ones.
  Arrow keys walk the volume slider along the same 5% grid the volume commands use (`DialogPanel`
  reports `.increment` / `.decrement` and `DialogController` applies `VolumeLevel.stepped`, so the
  panel never learns what a volume step is); click-away resolves as a dismissal. ↵ that commits an
  input method's marked text never confirms, and a multi-line accessory takes ↵ as a line break, so
  its dialog confirms on ⌘↵ and its default button advertises that instead.
- **Async, not modal.** Presentation is `async` (`withCheckedContinuation`), so there is no nested run
  loop. A held hotkey can't stack dialogs: while one is up, a second request resolves immediately as a
  dismissal — which is why the old `isConfirmingCommand` re-entrancy flag is gone.
- **Entrance and exit.** `DialogPanel` is an `AnimatedPanel` on `.documentWindow`, so a dialog opens
  and closes with the same native bounce as Settings and the launcher. AppKit scales the whole window,
  shadow included; a SwiftUI scale of the content inside the full-size shadow produced a transient rim.
  The continuation resumes **before** `orderOut`, so confirming Restart is never held up by animation.
  Other borderless surfaces retain the shared `Duration.enter` / `Duration.exit` timings and
  `PanelTransition` behavior.
- **Non-activating**, like the palette: the dialog takes key focus for its own keys without pulling app
  focus off whatever the user was in. It sits at `.dialog`, above the palette's `.palette`, and is
  centred on the **cursor's** display with the same slight optical lift the palette uses.
- **`VolumeSlider`** uses SwiftUI's native `Slider`, paired with a monospaced-digit percentage in the
  same `volumeReadout 38` slot the HUD uses, so the row does not resize between `0%` and `100%`.
  Pointer interaction stays native; the arrows still walk the 5% grid through `DialogPanel`.
- **`VolumeHUDController`'s box** is the readout for the volume/mute commands, since macOS only
  draws its own HUD for real media keys and a CoreAudio change would otherwise be silent. It exists
  because a level needs an actual bar and number, not a one-line message: speaker glyph
  (`dialogIcon 32`, neutral `Color.primary` — a level isn't a success/warning statement), the bar, then
  the level as monospaced text beside it, in a fixed `volumeReadout 38` slot so the track can't resize
  as the number runs 0% → 100% — the same trick `VolumeSlider` uses, since the two now read as one
  control in two places. That slot is measured, not guessed: 38 is the widest string it ever holds
  ("Muted", 36pt in `rowTrailing`) plus a hair, because every point of slack is subtracted straight off
  the track. Fixed `hudWidth 200 × hudHeight 100`, with **asymmetric padding** — `xxl` 20 vertical,
  `xl` 12 horizontal — since 20pt of side padding costs a fifth of a 200pt box where the same token on
  a 420pt dialog costs a twentieth, and the bar is the content here.
  Muted prints `Muted`, not `0%`: the bar is already empty, so a
  number would either contradict it or hide the level the user comes back to. Auto-dismisses after
  `Duration.volumeHUD` (1.6s); a repeat command updates the shared `VolumeState` and calls
  `HUDPresenter.extend()`, so the bar slides to its new value in place instead of replaying the
  entrance.
- **`MessageHUDController`'s pill** is every _other_ transient
  confirmation: Custom Commands confirming a run, and every system action whose effect
  is invisible (`Trash Emptied`, `Hidden Files Shown`, `Bluetooth Off`). One capsule shape, sized to
  its message (`hudMaxWidth 420` ceiling), clipped to a `Capsule()`, with a plain glyph leading the
  message: `checkmark` green for `.success`, `exclamationmark` red for `.danger`,
  `info` secondary for `.neutral`. The glyph's tone also lights the glass — a faint radial glow from
  behind it and a hairline rim that fades across the message, the same treatment an extension toast
  restates in its own feature. **Here the glyph is the tone** — the
  one place that's true, because a pill has no subject to name the way a dialog does; the message
  already says what happened ("Trash Emptied"), so the icon only has to say how it went. The mapping is
  `fileprivate` in `MessageHUDView.swift` precisely so nobody can reach for it when building a
  `DialogRequest`, where the icon rule is the opposite. It leads, as an extension toast's does, so the
  outcome lands at a glance before the sentence is read. Auto-dismisses after
  `Duration.messageHUD` (2.4s) — longer than the volume box, since a sentence needs reading time and a
  level only needs a glance — and a repeat call replaces rather than stacks.
- **The same pill reports work still running**, through `showProgress(message:onCancel:)`: a Quick Action set to
  replace has no panel to watch the answer arrive in, so the pill says `Fixing Grammar…` in its place
  and the result message replaces it when the model is done. Its leading mark is a spinner rather
  than a tone, which is why `MessageHUDView.Accessory` exists — a tone says how something _went_, and
  nothing has gone anywhere yet. When `onCancel` is provided, hovering over the pill lights it up,
  turns the spinner into an `xmark`, and clicking anywhere on the pill cancels the in-flight task.
  The spinner is **`progress.indicator` with
  `.symbolEffect(.variableColor)`, never a `ProgressView`**: AppKit draws that one itself and ignores
  every tint given to it, so a blue spinner is only reachable as a symbol. Progress has no natural
  dwell, so it is shown with `dwells: false` and stays up until something replaces it or
  `HUDPresenter.dismiss()` runs — the caller owns that, and `QuickActionCoordinator.produce` pairs the
  two with a `defer` so a throw or a cancellation cannot strand it.
- **`HUDPresenter`** is what keeps those two controllers from duplicating each other: one panel at a
  time, replace rather than stack, fade in, sit out its dwell, fade away, centred horizontally on
  a screen. The two HUDs differ only in their content, their anchor (`edgeInset(hudEdgeOffset 48)` for
  the pill, `heightFraction(0.12)` for the box) and how long they dwell — so those are the presenter's
  three arguments. **It sizes its window from a local, never from `host.frame` after attaching the
  content view**: assigning a content view resizes it to the window's current content rect, which is
  zero on a fresh panel, and a zero-width window "centers" with its leading edge on the screen's
  midline — visible only on the session's first HUD, which is what makes it easy to miss. Add a
  third HUD by constructing another presenter, not by teaching an existing controller a second shape.

## Scrollbars

Source: `DesignSystem/Scrolling/ThinScrollbar.swift`.

Custom thin overlay scrollbar (the native one flashes and reserves a gutter inside a transparent panel).
`.hideNativeScrollers()` on the scroll _content_ forces the backing `NSScrollView` to a hidden `.overlay`
style; `.thinScrollbar()` on the scroll view draws a hairline thumb (`Color.primary` alpha 0.30 rest →
0.42 hover → 0.5 drag) that fattens on hover, with a faint rail revealed only while hovering/dragging.

Routing: the palette lists (App Launcher, Clipboard History, Calculator History) use
`.thinScrollbar()` + `.hideNativeScrollers()`; the Clipboard preview (right pane) and every Settings
pane take the native scroller as-is. Don't reintroduce native scrollers on the palette lists.

**Native scrollers are overlay app-wide, set once.** `AppDelegate.applicationWillFinishLaunching`
writes `AppleShowScrollBars = WhenScrolling` into Tinycast's own defaults domain, which outranks the
global one. Under the system's "Automatic" setting AppKit otherwise switches every scroll view to
thick legacy scrollers the moment it sees a mouse — a scroll view is born overlay and flips ~half a
second later, which read as a thick bar flashing at the right edge of each pane. There is no
per-scroll-view shim: chasing that flip after the fact is what caused the flash.

---

## The room preview

The one full-screen surface besides the drop guides, and like them a readout: one click-through,
never-key panel per display at `.paletteDropGuide`, under the palette. It is the exception to "glass
only on floating controls" in the other direction — the whole desk is `NSVisualEffectView`
`.fullScreenUI` blurred behind the window and dimmed by `roomPreviewDim`, so only the cards read.

A card is a solid window-to-be, not a row: `Theme.Radius.roomCard` (16), `roomCardFill` in both
appearances so the desk never shows through it, a `roomCardStroke` accent border, and one shadow.
Its title bar carries three quiet dots, the app name (`.headline`) and the window title. The icon
grows to `roomCardIconLarge` on a card larger than 320 pt both ways, hides on one shorter than 160,
and moves out from under the palette.

Motion is `Theme.RoomMotion.glide` for a card that changes place, a fade for one that arrives or
leaves, and `fadeIn`/`fadeOut` for the panels; Reduce Motion, or **Show animations** off, removes all of it. See
[features/window-rooms.md](features/window-rooms.md#the-preview).

## Dialog accessories

A dialog carries at most one control. `DialogAccessory` defines `.volume` for the Set Volume
prompt and `.clipboardText` for Edit Entry. `claimsArrowKeys` sends arrow keys to the volume
slider. `acceptsLineBreaks` lets the Edit Entry field take Return.

The first text field or text view takes focus from `DialogController.windowDidBecomeKey`, never from
the view. When the panel turns key AppKit picks its own first responder — the Cancel button with
Keyboard navigation on — and over another app that happens only after `show` returns, so focus a
SwiftUI view asks for loses to it. The panel can also turn key inside `makeKeyAndOrderFront`, before
SwiftUI has built the field, so `DialogPanel.focusFirstTextField` lays the content out first.

## The palette search field

Its placeholder is drawn by Tinycast, not by the field's `prompt` — an `NSTextField` renders a prompt
through either its cell or its (one point taller) field editor, so a real prompt steps vertically when
focus moves. Don't reintroduce `prompt:` on that field. Drawing it costs one thing the real prompt
gets free: it must be gated on `PaletteState.isComposing` as well as an empty query, or it sits under
an IME's marked text. See
[features/palette.md](features/palette.md#the-placeholder-is-tinycasts-not-the-fields).

## Rules for agents working on the UI

- **Restyle from rendered screenshots, not guessed values.** Compare rendered screenshots over a light desktop. There's no screen-recording from the shell here — verify AppKit rendering with a `swiftc` harness that prints layer state, and let the user do visual sign-off.
- **Don't add behavior that wasn't requested.** A restyle changes appearance, not interaction — keep selection/scroll/dismiss/focus flows exactly as they are unless the task is about them.
- **New tokens go in `Theme`**, referenced everywhere. No magic numbers in views.
- **Keep the shared grammar shared.** If you change row insets, the `fill` precedence, section-header style, or keycap style, change it for _all_ lists — divergence is the bug, not the feature.
- **Build & verify** with the real toolchain (see [`development.md`](development.md)); a design change that doesn't compile under Swift 6 mode isn't done.
