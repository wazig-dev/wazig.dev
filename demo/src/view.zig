//! The interface: the stage, its sliders, and the sidebar.
const std = @import("std");
const ui = @import("nanoui").ui;
const App = @import("app.zig");
const stage = @import("stage.zig");
const sidebar = @import("sidebar.zig");

pub const theme: ui.Theme = blk: {
    var t: ui.Theme = .dark_theme;
    t.background = .hex(0x05070d);
    t.surface = .hex(0x0f1524);
    t.surface_hover = .hex(0x1a2338);
    t.text = .hex(0xe8ebf2);
    t.muted = .hex(0x9aa6bd);
    t.border = .hex(0x2a3550);
    t.accent = .hex(0x4db5ff);
    t.accent_hover = .hex(0x7fcbff);
    t.accent_text = .hex(0x03121f);
    t.track = .hex(0x222c44);
    t.danger = .hex(0xff8a7a);
    t.font = font;
    t.mono_font = font;
    break :blk t;
};

const font = "JetBrains Mono";

/// Below this width the sidebar covers the stage instead of sitting beside it.
pub const narrow = 760;
pub const sidebar_width = 360;

pub fn view(app: *App, c: *ui.Context) void {
    c.theme_chosen = theme;
    const open = app.sidebar orelse (c.size.w >= 1100);
    const beside = c.size.w >= narrow;
    const stage_width = if (open and beside) c.size.w - sidebar_width else c.size.w;
    const uncovered = if (open and !beside) 0 else stage_width;
    if (app.sent_layout == null or !std.meta.eql(app.sent_layout.?, .{ uncovered, open })) {
        app.sent_layout = .{ uncovered, open };
        app.stale = true;
        app.send(.{ .layout = .{ .stage_width = uncovered, .sidebar_open = open } });
    }

    const root = ui.div(c).row().sizeFull().bg(theme.background);
    defer root.end();
    {
        const size: ui.Size = .{ .w = stage_width, .h = c.size.h };
        const area = ui.div(c).w(size.w).h(size.h).clip();
        defer area.end();
        _ = area.interaction();
        stage.draw(app, c, size);
        controls(app, c, size);
        if (!open) openButton(app, c, size);
        dropZone(app, c, size);

        const mouse = c.input.mouse;
        const over = c.hot == area.id() or c.active == area.id();
        app.tick(c.alloc(), c.time, size, if (over) mouse else null, c.input.down);
    }
    if (open) sidebar.view(app, c, if (beside) sidebar_width else c.size.w, beside);
    dragPreview(c);
}

/// The sliders of the selected layer, along the bottom of the stage.
fn controls(app: *App, c: *ui.Context, size: ui.Size) void {
    const layer = app.selectedLayer() orelse return empty(app, c, size);
    const margin: f32 = if (size.w < narrow) 8 else 16;
    const outer = ui.div(c).absolute().w(size.w).h(size.h).p(margin).column().justifyEnd().itemsCenter();
    defer outer.end();
    const width = @min(size.w - 2 * margin, 860);
    const panel = ui.div(c).w(width).column().gap(10).px(14).py(10).rounded(12).bg(theme.surface.alpha(0.86)).border(theme.border).occlude();
    defer panel.end();

    {
        const bar = ui.div(c).row().wFull().gap(4).itemsCenter();
        defer bar.end();
        const name = ui.div(c).grow().row();
        ui.text(c, layer.visual.info.title, .{ .size = 14, .weight = .semibold, .truncate = .ellipsis });
        name.end();
        if (iconButton(c, if (app.playing) "pause.fill" else "play.fill", if (app.playing) "Pause" else "Play")) app.playing = !app.playing;
        if (iconButton(c, "arrow.clockwise", "Reset the sliders")) {
            layer.visual.reset();
            if (layer.effect) |*effect| effect.reset();
            app.stale = true;
        }
        if (iconButton(c, if (app.controls) "chevron.down" else "chevron.up", if (app.controls) "Hide the sliders" else "Show the sliders")) app.controls = !app.controls;
    }
    if (!app.controls) return;
    sliders(app, c, &layer.visual, width - 28);
    if (layer.effect) |*effect| {
        ui.divider(c);
        ui.text(c, effect.info.title, .{ .size = 13, .weight = .semibold });
        sliders(app, c, effect, width - 28);
    }
}

fn sliders(app: *App, c: *ui.Context, visual: *App.Visual, width: f32) void {
    const gap = 18;
    const fits: usize = @intFromFloat(@max(1, @floor((width + gap) / (150 + gap))));
    const count = visual.info.params.len;
    if (count == 0) return;
    // As few rows as fit, evenly filled.
    const rows = std.math.divCeil(usize, count, @min(fits, 6)) catch unreachable;
    const columns = std.math.divCeil(usize, count, rows) catch unreachable;
    const cell = (width - gap * @as(f32, @floatFromInt(columns - 1))) / @as(f32, @floatFromInt(columns));
    var i: usize = 0;
    while (i < visual.info.params.len) : (i += columns) {
        const line = ui.div(c).row().gap(gap);
        defer line.end();
        for (visual.info.params[i..], visual.values[i..], 0..) |param, *value, n| {
            if (n == columns) break;
            const box = ui.div(c).column().w(cell).gap(2);
            defer box.end();
            const label = ui.div(c).row().wFull().justifyBetween().gap(6);
            ui.text(c, param.name, .{ .size = 12, .color = theme.muted, .truncate = .ellipsis });
            if (@abs(param.max - param.min) >= 20 or param.step >= 1) {
                ui.textf(c, .{ .size = 12, .tabular = true }, "{d:.0}", .{value.*});
            } else ui.textf(c, .{ .size = 12, .tabular = true }, "{d:.2}", .{value.*});
            label.end();
            if (ui.slider(c, value, .{ .min = param.min, .max = param.max, .width = .fill, .label = param.name })) {
                if (param.step > 0) value.* = std.math.clamp(param.min + @round((value.* - param.min) / param.step) * param.step, param.min, param.max);
                app.stale = true;
            }
        }
    }
}

fn empty(app: *App, c: *ui.Context, size: ui.Size) void {
    const box = ui.div(c).absolute().w(size.w).h(size.h).column().center().gap(14).p(24);
    defer box.end();
    if (app.pending.items.len > 0) return;
    ui.text(c, "Nothing is on the stage.", .{ .size = 16, .color = theme.muted });
    if (ui.button(c, "Bring back the letters", .{ .variant = .primary }).clicked) app.addGallery(0);
}

fn openButton(app: *App, c: *ui.Context, size: ui.Size) void {
    const outer = ui.div(c).absolute().w(size.w).p(12).row().justifyEnd();
    defer outer.end();
    if (ui.button(c, "Add visuals", .{ .icon = "plus" }).clicked) app.sidebar = true;
}

/// Where a gallery card or a file lands.
fn dropZone(app: *App, c: *ui.Context, size: ui.Size) void {
    const area: ui.Rect = .{ .w = size.w, .h = size.h };
    if (ui.dropTarget(c, area)) |index| app.addGallery(@intCast(index));
    if (!app.dropping and ui.dragOver(c, area) == null) return;
    const box = ui.div(c).absolute().w(size.w).h(size.h).p(10);
    defer box.end();
    const frame = ui.div(c).sizeFull().rounded(14).border(theme.accent).borderW(2).dashed().center().bg(theme.accent.alpha(0.07));
    defer frame.end();
    ui.text(c, "Drop it here", .{ .size = 20, .weight = .semibold });
}

fn dragPreview(c: *ui.Context) void {
    const drag = ui.dragging(c) orelse return;
    const box = ui.div(c).fixed().layer(5).offset(drag.point.x + 10, drag.point.y + 10).px(12).py(8).rounded(8).bg(theme.surface_hover).border(theme.accent);
    defer box.end();
    ui.text(c, App.gallery[@intCast(drag.payload)].title, .{ .size = 13 });
}

/// A button that is only an icon. `label` is what it is called.
pub fn iconButton(c: *ui.Context, icon: []const u8, label: []const u8) bool {
    const box = ui.div(c).w(30).h(30).rounded(7).center().hover(theme.surface_hover).control().tooltip(label, .{});
    defer box.end();
    c.addA11y(box.index, .button, label, "", false, true);
    ui.icon(c, icon, .{ .size = 14, .color = theme.text });
    return box.clicked();
}
