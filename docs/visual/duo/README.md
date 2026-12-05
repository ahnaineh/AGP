# Duo design

The Duo look for the desktop app: four themes, each with light and dark modes, warmer type, and a calmer layout that keeps every feature of the `feat/desktop-ui-redesign` branch. Avocado light is the default.

The screens live in `canvas/` as editable design files (`*.dc.html`, laid out by `canvas.json`). They open in the Design canvas they were made in. `duo-themes.json` holds every colour as data.

## Screens

| Screen | File | Features from the redesign branch it shows |
|---|---|---|
| Home | `App-Home.dc.html` | Ask box, the six features appearing one after another, theme picker |
| Ask | `App-Ask.dc.html` | Cited answer, evidence inspector (verified excerpt, copy quote, open in meeting), quick prompts, meeting scope, model choice, saved answers |
| Meeting | `App-Meeting.dc.html` | Transcript with cited lines highlighted, decisions, to-dos with owners, calendar draft with an unstated time left blank, ask about this meeting |
| Recording | `App-Recording.dc.html` | Floating recording bar (timer, pause, stop, timestamped note), live Arabic + English transcript with interim text, microphone and system audio routes, auto-start, pop-out window |
| Memory | `App-Memory.dc.html` | Personal memory with search, add, edit, forget, replaced entries, use in answers this session |

`Main`, `Memo` and `TwoPane` are the three first directions. TwoPane (transcript and assistant side by side) is the one the app screens build on.

## Themes

Avocado is the default. Each cell is light / dark.

| Token | Avocado | Figs | Sea | Sunflower |
|---|---|---|---|---|
| `bg` | #FBFCF5 / #141810 | #FCF9FB / #17101A | #F6FAFB / #0B171C | #FFFCF0 / #121211 |
| `surface` | #FFFFFF / #1E2418 | #FFFFFF / #221824 | #FFFFFF / #112229 | #FFFFFF / #1C1C1A |
| `panel` | #F4F7E8 / #192014 | #F6EEF3 / #1D1520 | #EBF4F6 / #0E1D23 | #FFF6D6 / #171715 |
| `line` | #E2E7D0 / #2E3622 | #EBDDE6 / #33263A | #D8E6EA / #1E343C | #F1E4B5 / #2E2D29 |
| `lineStrong` | #CFD6B8 / #3F4A2E | #D9C3D2 / #46354D | #BCD3DA / #2B4852 | #E3CD86 / #403E38 |
| `text2` | #3C4432 / #D3DAC2 | #4A3646 / #DCCAD7 | #2A4650 / #C3D8DE | #3A382F / #DEDACB |
| `muted` | #5E6650 / #A3AD8E | #6E5A69 / #B09CAD | #4E6A73 / #8FAAB2 | #5F5B4C / #A9A595 |
| `ink` | #3B2415 / #EEF2E2 | #2E1A2A / #F4EAF2 | #0E2A33 / #E6F2F5 | #1C1B17 / #F7F3E6 |
| `primary` | #6B3E23 / #C08A5C | #6E2F5E / #C98BB8 | #0F5E73 / #5CC6D3 | #1C1B17 / #F2C230 |
| `onPrimary` | #FFFFFF / #1E120A | #FFFFFF / #24101F | #FFFFFF / #052028 | #FFFFFF / #1C1B17 |
| `accent` | #9DB84A / #A9C45A | #D9668C / #E77C9F | #3FB5C2 / #4FC9D6 | #F2B705 / #F5C518 |
| `accentSoft` | #EEF3D6 / #2A3419 | #FBE7EE / #33192A | #DDF2F4 / #12323A | #FFF1C2 / #33290C |
| `selected` | #E6EECB / #323D20 | #F3DDE8 / #3D2135 | #CFEBEF / #163C45 | #FDE9A6 / #3F3210 |
| `cite` | #4F6B22 / #B9D46E | #8E2F52 / #F29AB8 | #0B6577 / #7DDAE5 | #7A5A00 / #F7D460 |
| `rec` | #D9603B / #E0734F | #D9603B / #E0734F | #E06A4F / #E8795C | #D9603B / #EF7A5A |

`primary` fills buttons, the record control and the user's message; `accent` is the second dot of the logo, highlights and the Home feature cards; `cite` is the colour of source numbers and timestamps.

### Mapping to `AgpThemeTokens`

| `AgpThemeTokens` | Duo token |
|---|---|
| `canvas` | `bg` |
| `sidebarSurface`, `surfaceSubtle` | `panel` |
| `surface`, `surfaceElevated` | `surface` |
| `surfaceSelected` | `selected` |
| `userBubble` / `userBubbleText` | `primary` / `onPrimary` |
| `borderSubtle` / `borderStrong` | `line` / `lineStrong` |
| `textPrimary` / `textSecondary` / `textMuted` | `ink` / `text2` / `muted` |
| `accent` / `accentForeground` | `primary` / `onPrimary` |
| `accentSoft`, `citationBg` | `accentSoft` |
| `citationBorder` | `accentLine` |
| `citationText` | `cite` |
| `recording` | `rec` |
| `companion` | `accent` (Duo's colour; see below) |

### Duo, the character

The logo is two quote marks whose tails meet in a heart: the mirrored one on the left is **you** (`accent`/`primary`), the one at your right hand is **Duo**, your second (`companion`), with a small face. The vectors are in `logo/quote-pair/`, and `logo/quote-pair/duo-character-sheet.html` shows the poses, dark themes and icon sizes. In the app the mark is drawn in code (`apps/agp/lib/ui/duo/`), so it follows the theme.

`companion` must keep 3:1 contrast against `canvas` and stay visibly distinct from `accent` (OKLab distance at least 0.08); a test checks every palette. Where the `accent` above fails that, Duo uses a nearby shade:

| Palette | Light | Dark |
|---|---|---|
| Avocado | #7F9825 (darker #9DB84A) | #A9C45A |
| Figs | #D9668C | #FA7EA0 (brighter #E77C9F) |
| Sea | #189CA9 (darker #3FB5C2) | #7FE3BE (seafoam; #4FC9D6 matched the primary) |
| Sunflower | #BD8400 (ochre; #F2B705 was too light) | #9FCB62 (leaf; #F5C518 matched the primary) |

App and OS icons cannot follow a theme, so they always use Avocado: a #6B3E23 tile, a #FBFCF5 "you" and a #A9C45A Duo. `apps/agp/tool/generate_duo_icons.py` regenerates them.

## Type

| Use | Font |
|---|---|
| The name "Duo", headings, answers | Fraunces, soft axis at 100, weight 600 |
| Everything else in the interface | Bricolage Grotesque |
| Timestamps and source numbers | IBM Plex Mono |
| Arabic text | IBM Plex Sans Arabic |

Readex Pro is the alternative when one font should carry both Arabic and English. Body text is 16–17 px, labels 13 px, answers 21 px, the header 19 px with "Duo" at 30 px.

## Layout and motion

- The header is the theme's `accentSoft` with the current page on a `surface` pill, and holds the theme picker: one split circle per theme with its name on hover, and a light/dark switch.
- Side panels (evidence, meeting summary, audio routes) float as rounded cards with a soft shadow in the theme's `ink` colour.
- The ask box and the recording bar float gently (10 px over 5 s). Home's feature cards rise in one after another, then float at different rhythms. Cards lift on hover; the recording dot pulses; audio meters move.
- All motion stops under the system's reduce-motion setting.
