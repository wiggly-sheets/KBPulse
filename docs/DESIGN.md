# Design plan

KBPulse is a menu bar utility with one Settings window. It is invisible
until used: the menu bar icon and the Dock icon are both optional, and
opening Settings is the only window the app ever shows.

## Archetype

Menu bar extra plus a standard Settings scene. The app menu gets the
system Settings item (Command-,) for free from the `Settings` scene, and
the menu bar menu opens the same window. The window title is the app
name, as macOS expects.

## Information architecture

Three tabs in one Settings window:

- **General** — the engine master switch, haptics, the active theme,
  launch at login, the command line install, icon display, LED effects,
  and Accessibility and runtime status.
- **Themes** — a master-detail editor. The sidebar lists themes with
  search; the detail pane edits one theme in Design, Reactions, and
  Info sections, with Save and Preview in the header bar.
- **Hooks** — event hooks grouped by category, each row with an enable
  toggle, an Edit button that opens the hook editor sheet, and drag
  reorder by the handle.

## Command map

- Command-, — Settings, from the app menu and the menu bar menu.
- Command-S — Save theme, in the Themes detail header.
- Command-Z / Command-Shift-Z — undo and redo theme structural edits
  (add, duplicate, delete, and move animations; delete theme; delete hook).
- Return — the default action in sheets (Save in the hook editor).
- Escape — Cancel in sheets and alerts.
- Command-Q — Quit KBPulse, from the menu bar menu.

## States

- No themes: the sidebar invites creating or importing a theme.
- Search with no matches: the standard "no results" view for the query.
- No theme selected: the detail pane prompts for a selection.
- No hooks: an empty-state note with the Add Hook action below.
- Unsaved theme edits: an "Edited" marker in the header and a dot in
  the sidebar, plus a discard confirmation before switching themes.
- Errors: always an icon, a word, and the message together — never
  color alone. Help text lives in section footers, not form rows.

## Rules applied

- Requires macOS 15 or later.
- System controls in grouped forms; no glass on content. Cards, curves,
  and agent chips use a quiet translucent fill. The only prominent button
  style is the one completing action (Save theme, Add Hook, Install,
  Save hook).
- Windows open with nothing focused, except the New Theme sheet, whose
  only job is typing a name, and alert text fields, which must focus to
  type.
- Settings pages size to their content up to a maximum height, then
  scroll. The Themes editor fills the window because it is a
  master-detail pane, not a settings page.
- One accent color. Category icons in Hooks carry no tint; status dots
  and icons are always paired with words or help text.
- Non-master toggles in window forms use mini control size. Labels are statements
  ("Active theme", "Show icon in"), not nouns.

## Feeling

Quiet and out of the way. The Settings window looks like every other
macOS Settings window, so nothing about KBPulse needs learning.