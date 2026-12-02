# Slate Tab Groups

> **File notes:** Describes Slate's native sidebar tab groups, in-place contiguous ordering, color tinting, inline renaming, drag-and-drop workflows, and persistence across sessions and Spaces.

Tab Groups let you organize related tabs directly inside the vertical sidebar without leaving your workspace or forcing tabs to the top of the list.

## Organization & Layout

- **In-Place Contiguous Grouping:** Groups stay in place where their tabs sit rather than jumping above ungrouped tabs. Group members stay contiguous beneath their group header inside a seamless continuous rounded container (`SlateCapsuleRow`).
- **Active-Tab Peek When Collapsed:** Collapsing a group hides its inactive tabs while keeping the currently active tab (or active Split View pair) visible directly beneath the collapsed header. Switching away to a tab outside the group hides the peeking row automatically.
- **Color Palette:** Each group supports **None**, **Neutral** (default), or 9 curated tint colors (**Grey**, **Blue**, **Red**, **Yellow**, **Green**, **Pink**, **Purple**, **Cyan**, **Orange**). Colored groups retain a subtle tinted folder icon and container box at rest (both expanded and collapsed); neutral groups reveal their container cleanly when expanded or hovered.
- **Aligned Header & Hover Controls:** Folder icons and titles align cleanly with ungrouped tab rows. Collapsed groups show a subtle tabular tab count badge; hovering the header reveals rounded `+` (**New Tab in Group**) and `×` (**Close Group**, or Option-click to **Ungroup**) action buttons.

## Drag-and-Drop & Inline Editing

- **Drag Tab onto Tab:** Dropping a tab onto an ungrouped tab creates a new auto-named group in place containing both tabs, with clear drop-target highlight feedback. Dropping a tab onto a grouped tab or group header adds it to that group.
- **Drag Out to Ungroup:** Dragging a grouped tab into a gap between ungrouped tabs removes it from its group. Groups automatically dissolve when their last tab is closed, pinned, or dragged out.
- **Drag Group Header to Reorder:** Drag any group header vertically to move the entire group block anywhere in the sidebar.
- **Inline Rename:** Double-click a group header, choose **Rename** from the context menu, or create a new group via `⌘G` / **Add to New Group** to edit the group title inline inside a high-contrast rounded focus box (`Enter` or focus loss commits; `Esc` cancels). Background tab refreshes never disrupt active typing.

## Menus, Opener Inheritance & Persistence

- **Group Context Menu:** `New Tab in Group`, `Copy All Links`, `Duplicate Group`, `Rename`, `Color` submenu with color swatches, `Collapse / Expand Group`, `Ungroup`, and `Close Group`.
- **Tab Context Menu:** `Add to New Group`, `Move to Group` (with color swatches), and `Remove from Group`.
- **Opener Inheritance:** New popup or link tabs opened from a grouped tab automatically join the opener's group.
- **Persistence:** Group titles, colors, membership, ordering, and collapsed state persist across restarts in `session.json` (`platform/macos/session_store.mm`) and across Space switches in `spaces.json` (`platform/macos/spaces_manager.mm`).

## Files

```text
core/resource_controller.h      TabGroup struct (id, title, collapsed, color)
core/tab_model.h / .cc          Color updates, contiguous placement, group move, empty-group pruning
platform/macos/session_store.mm JSON session persistence for groups and colors
platform/macos/main.mm          SlateGroupHeader, SlateCapsuleRow, drag-and-drop, menus, Space parking
tests/tab_model_tests.cc        Unit tests for colors, ordering, and empty-group cleanup
tests/session_store_tests.mm    Session round-trip tests including group color and collapsed state
```
