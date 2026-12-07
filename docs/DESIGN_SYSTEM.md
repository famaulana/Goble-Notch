# Goble Notch — Design System (code ↔ mockup)

Source of truth for values: `GobleNotch/DesignSystem/Tokens.swift`. Mockup: Claude Design canvas "Goble Notch — Liquid Glass Notch Mockup".

## Surfaces
| Surface | Code | Look |
|---|---|---|
| Closed notch + ears | `NotchRootView` → `AnchorFade(openness: 0)` | Pure black, fuses with the camera housing |
| Open body | `SmokedGlassBody` (NSGlassEffectView on 26, `.hudWindow` on 14/15) masked by `NotchShape` + `AnchorFade(openness: 1)` + `GlassEdge` | Black top 30 pt → smoked glass by 100 pt, 1 px edge brightening toward the bottom |
| Floating pieces (toast, hidden-icons bar, hint capsule) | `.smokedGlass(in:)` | `.glassEffect(.regular.tint(black 45%).interactive())` on 26; tint + ultraThin material + top highlight + soft shadow on 14/15 |
| Inner cards (Today) | `.glassCard()` | 7 % white fill, 8 % ring, 16 % top highlight |
| Shake-to-Act bubbles | `.lensGlass(hovered:)` + `lensRim` Metal shader | Clear centre, bent rim, RGB fringe, specular top-left; hovered = blue tint + pink glow + 1.12× |
| Reduce Transparency | all modifiers | Solid `#0A0A0E` |

## Geometry
| Token | Value |
|---|---|
| Open body | 600 × 236 pt (Mirror 300 pt tall) |
| Bottom radius | 10 closed / 32 open |
| Concave shoulder | 6 closed / 10 open |
| Ear width | 64 pt each |
| Virtual notch | 190 pt × menu-bar height |
| Lens bubble | 92 pt, max 6 |
| Header / dots | 30 pt / 14 pt |

## Spacing & layout spec (pt)
4-pt scale: `xxs 2 · xs 4 · s 8 · m 12 · l 16 · xl 24` (`Tokens.Spacing`). No other padding values in views.

**Closed notch** (`Tokens.Closed`)
| Part | Value |
|---|---|
| Shape height | = hardware notch height (`safeAreaInsets.top`), or menu-bar height on the virtual pill. **Never taller**, except Pip's chin |
| Shape width | notch width, + 64 per side when a feature owns the ears |
| Bottom radius / top shoulder | 10 / 6 |
| Ear content inset | 14 from the outer edge (clears the 10 pt corner), 8 from the notch edge → 42 usable |
| Ear content | vertically centred in the notch height; art/thumb 18 × 18, radius 4; text 11 semibold tabular; SF Symbols 12 |
| Pip's chin | tab 36 × 13 under the centre only, radius 6.5, 4 pt concave fillet into the notch; Pip 10 pt tall, 2 pt above the chin bottom |

**Open body** (`Tokens.Open`), 600 × 236 (Mirror 300). Revised 30 Nov 2026 after an audit against macOS conventions (20 pt is a comfortable minimum click size; Apple suggests ~12 pt padding around bezeled elements and ~24 pt around unbezeled ones):
| Part | Value |
|---|---|
| Vertical rhythm | notch height + 2 → **header 30** → **8** → content → **6** → **dots 14** → **8** to the edge |
| Side inset | 24 for header and content (the chevrons live inside this inset, centred on the content) |
| Page top row | every page starts with a **SectionBar**, 24 tall: label (+ count) left, actions right, 4 pt apart |
| Label row → content | 8 |
| Cards | gap 8 between cards, 12 padding inside, radius 16 |
| Tiles (shelf, clipboard) | gap 12; 8 inside |
| List rows | 28 tall |
| Icon buttons | visible circle 22–38, **hit area never under 28 × 28** |
| Music / Mirror | content centred vertically in the content area; Mirror preview 320 × 180 (16:9) |
| Bottom radius / shoulder | 32 / 10 |

## Type & colour
SF Pro, tabular digits for every time/size. Text `#F5F5F7`, secondary `#8E8E93`, tertiary `#636366`. Accents used sparingly: green `#30D158` progress, blue `#0A84FF` today/selected/hovered zone, pink `#FF37C7` lens glow, orange `#FF9F0A` meeting dot.

## Motion (one spring everywhere)
| Name | Spring | Used for |
|---|---|---|
| `.notch` | 0.42 s, bounce 0.22 | open/close, ear ↔ body morph, body height |
| `.page` | 0.36 s, bounce 0.10 | horizontal page slide, page dots |
| `.zonePop` | 0.40 s, bounce 0.45 | bubble entrance (30 ms stagger), 1.12× hover |
| `.bud` | 0.50 s, bounce 0.28 | toasts / floating glass budding from the notch |
| `.notchQuick` | 0.26 s, bounce 0.12 | hover circles, toggles, list inserts |

**Liquid-glass pulse** (`LiquidMotion.swift`), 0.75 s after each state change, then fully off:
| Moment | Effect |
|---|---|
| Hover closed notch | "breathes out" +10 pt wide, +3 pt tall (`.notchQuick`) as anticipation |
| Open | bottom edge sags like a hanging glass drop and wobbles back (damped spring, 18 pt); a ring of refracted light (white core, pink/blue fringe) spreads from the camera while the content settles from 98 % and rides the sag; a light sheen sweeps the rim left → right |
| Close | body pulls up into the notch (−9 pt wobble) |
| Ears appear | small 4 pt squish |
No shader on the content: SwiftUI can't rasterize the AppKit-backed controls inside (it shows a yellow "prohibited" placeholder), so the ring is a Canvas overlay. TimelineView paused outside the pulse. Reduce Motion → none of this.

Rules: shapes **morph** (animatable `NotchShape`), never crossfade; content fades in 80 ms after the shape starts (`.contentSwap`); the glass is drawn inside the animated shape; Reduce Motion → 0.15 s ease-out, no scale.

## Header & closed notch details
- Header centre = **Smart status** slot (job % → focus timer → meeting within 60 min → timer glyph) + date + **bold time**.
- Pet: pixel sprite on the menu bar **left of the closed notch** (84 pt strip, 1.5 pt/px), follows the cursor, click = pet; naps (still frame) when idle. Always on notch Macs, optional on the virtual notch.
- Header clock: date + time pinned to the exact centre; smart-status chip hangs off their left edge.
- Ear priority: compression > music > focus timer > meeting < 15 min > shelf > idle.
- Swipe stops (`PageGroup`): **Now** (Music | Notifications) · **Files** (Shelf | Clipboard) · **Today** · **Tools** (Widgets | Apps | Mirror) · **Agents** (Pro) · **Play**. Header tabs switch inside a stop: the chosen tab shows icon + name, the others icon only; a blue dot marks new notifications or shelf files. Each stop remembers its last tab.

## Components
`SmartStatus` · `GlyphButton` (white glyph + faint hover circle) · `PressScaleStyle` · `PageDots` · `SideChevron` · `StatusRing` · `SectionLabel` · `EmptyState` · `DropZoneBubble` · `ModifierHints` · `WaveformGlyph` · `PetSpriteView` · `Haptics`.
