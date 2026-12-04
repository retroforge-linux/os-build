# Plan: RetroForge's own OpenGamepadUI theme

**Branch**: `feat/retroforge-theme` (from main 89ac6752). **Status**: started 2026-12-05 (user: "I think we
should have our own OGUI theme and drop the others ... using https://retroforge.org/ for the palette",
design approved "look good", then "start in a branch"). Design: canvas "RetroForge OGUI theme",
https://claude.ai/artifact/PZr16jxnss8YwBuebWuyzE (Library, In game: quick bar, Palette → OGUI theme keys).

## Facts (OpenGamepadUI 0.47.0 + our patches 0004-0088, 2026-12-05)

| | Finding |
|---|---|
| F1 | A theme is a Godot `Theme` resource, `assets/themes/card_ui-<name>.tres`: a `General/colors/*` palette (background, foreground, comment, current_line, purple = the accent, cyan, green, orange, pink, red, yellow), `Status/colors/*`, per-control colors (Button font colors, `Slider/color`, `Toggle/color`) and ~20 StyleBoxes from `assets/styles/<name>/*.tres` (main_menu_panel, quick_bar_panel, settings_menu_panel, button_panel, expandable_card_panel, highlight, notification_panel, separator, ...: fill, corner radii, border, shadow). None of the four sets a font; Godot themes can (default_font + per-type fonts). |
| F2 | Shipped: Dracula, Darksoul, Water Vapor, Mountain (+ `dracula.tres`, the base the components use). Settings > General > Theme shows one button per theme (`general_settings_menu.tscn`, ThemeSetter nodes) and stores `general/theme` = the .tres path. `card_ui.gd` and `card_ui_overlay_mode.gd` load that setting, default `card_ui-darksoul.tres`; our OS platform (plugin retroforge_os.gd) sets no default. |
| F3 | Loaded directly, whatever the player picks: `dracula.tres` in the on-screen keyboard, `components/button.tscn`, `components/poster.tscn`, `notification_container.tscn`, `ootbe/network_select.tscn`; `card_ui-dracula.tres` in `card_ui_overlay_mode.tscn`. `chimeraos.gd` / `manjaro.gd` name themes as DEFAULT_THEME strings (not our platform). |
| F4 | The plugin references no theme file and no theme key (grep, 2026-12-05). |
| F5 | Our patches are applied with `patch -p1` (build-overlay.sh): text only, no binary (a font cannot travel in a patch). |
| F7 | The focused game card is marked by the others dimming (0057), the player's choice over an outline (Air X, 2026-11-26): the canvas's gold ring on the focused card is NOT applied; the theme's gold applies to buttons, rows, toggles, sliders. |
| F8 | Neither font has Cyrillic or Greek: ru_RU and el_GR text falls back to the system fonts (noto-fonts, in the image), as CJK already did. Labels use LabelSettings (assets/label/*.tres) with no font set, so they take the theme's default font unless given one. |
| F6 | Palette (retroforge.org stylesheets/extra.css): bg #10161d, steel #4a657b, steel-dark #2c3e50, steel-light #9fbbc6, gold #e2c88e, brass #bfa16f, white #eef3f6; site panels #18212b, footer #0b1016. Fonts: Space Grotesk (headings), Plus Jakarta Sans (body), both OFL. |

## Decisions (the design's tokens board; user: "go with the theme", 2026-12-05)

| | Decision |
|---|---|
| D1 | **One theme, ours**: `assets/themes/card_ui-retroforge.tres` + `assets/styles/retroforge/`, colors and styles as the canvas's tokens board (accent = gold #e2c88e on focus, selection, slider fills, toggles on; status green #8fcf9f, orange #e5a66b, red #e8807a, info #9fbbc6). An OGUI patch (user rule: OGUI's own defaults go in an OGUI patch, never the plugin). |
| D2 | **Always ours**: card_ui and overlay mode load it whatever `general/theme` says (a stored path to a removed theme must not break a player who had picked another). |
| D3 | **The others dropped**: the four card_ui themes, `dracula.tres` and their style folders deleted from the project; every direct reference (F3) pointed at ours; Settings > General's Theme title and buttons removed. |
| D4 | **Fonts**: Space Grotesk for titles/tabs/buttons, Plus Jakarta Sans for body text, as the theme's fonts. The .ttf files are PKGBUILD sources pinned to a google/fonts commit (sha256 measured by us), copied into the project in prepare(); nothing binary in the tree (F5); their OFL licence installed. |
| D5 | **Selected tab**: the tab's underline is the only mark of the selected tab, and with the steel separator color it barely showed: a gold 3 px `TabSeparator` type variation, for that one HSeparator. |

## Phases

Status 2026-12-05: phases 1-2 written (0089 + 0090, PKGBUILD font sources, lock row), first build of
0089 alone exported clean (no theme/resource errors); 0089+0090 build running. Not committed, no HW.

1. Theme patch (0089): card_ui-retroforge.tres + styles, made the only theme (D1-D3). Generated against a
   fresh 0.47.0 tree with 0004-0088 applied. Build the opengamepadui overlay package, relock its rows.
2. Fonts (D4): PKGBUILD sources + prepare() copy + licence; the theme's default_font / title fonts.
3. HW: hot-deploy the pck on a dev card; every main screen (home, library, game page, quick bar,
   settings, OSK, notifications, first boot, overlay mode) against the canvas.
4. Plugin pages: any hard-coded colors that clash with the new palette.

## Open

- Panel styles the canvas does not draw (power menu, context bar, search bar, plugin store card): derive
  from the same tokens.
- The home banner and focused card's god-rays (0008 Animated Effects): tint to gold or leave.
