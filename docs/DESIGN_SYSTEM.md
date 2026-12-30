# Design system

The app should feel like a professional native tool: Apple's pro apps, Notability, Linear, Figma. Calm, dense enough to work in, nothing playful, nothing that looks like a website.

## Layout

The owner's reference image, which is not in this repository, shows from left to right:

1. Sidebar: logo, sections, folders ("Courses"), offline indicator and settings at the bottom
2. Notebook list: search, All / Recent / Favorites, cards with a small cover
3. Editor: tabs on top, one toolbar row, the page on a dark background, page strip with zoom at the bottom
4. A narrow rail of engineering tools on the right. It is left out until its tools exist (Phase 3)

Sidebar and list can be hidden and resized. In portrait, or below a width of 1050 points, they appear on top of the editor. Landscape is the main layout. The page gets the space: panels open as popovers and close again.

## Tokens

Defined in `NoteEngine/Core/DesignSystem/Theme.swift`. Change values there only.

| Token | Dark | Light |
|---|---|---|
| `background` | `#101117` | `#EEF0F6` |
| `secondaryBackground` | `#171923` | `#F6F7FB` |
| `sidebar` | `#1B1D28` | `#FBFBFE` |
| `elevated` | `#222532` | `#FFFFFF` |
| `hover` | `#2B2E3E` | `#E6E8F2` |
| `text` | `#F5F5F7` | `#16171D` |
| `secondaryText` | `#A0A3B1` | `#5C6070` |
| `border` | `#303342` | `#D9DCE7` |
| `success` | `#48D597` | `#1E9E66` |
| `warning` | `#F5B942` | `#B97A00` |
| `error` | `#F06470` | `#CC3344` |

- Accent: chosen by the user, `#8B75FF` by default, read from `@Environment(\.accent)`.
- Corner radius: 8, 10 or 14 points (`Theme.Radius`).
- Fonts: the system font with its text styles, so that Dynamic Type works. Numbers that change use monospaced digits.
- Icons: SF Symbols only.
- Some UIKit views, mainly `SelectionView`, still contain literal colours. Do not add more; replace them when you work there.

## Rules

- **Paper is not part of the theme.** A white page stays white in dark mode, and ink never changes colour with the theme.
- Touch targets are at least 36 points in the toolbar and 44 elsewhere, even if the icon is smaller.
- Buttons without text have an accessibility label. New animations respect Reduce Motion.
- Planned features appear greyed out in the sidebar with their phase. Nowhere else.
- A failure is shown where it matters, in words that say what to do. Success needs a message only if the result is elsewhere (`Toast`).
- Anything destructive asks first or can be undone.
