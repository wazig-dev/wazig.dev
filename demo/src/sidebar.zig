//! The sidebar: what is on the stage, and three ways to add more.
const std = @import("std");
const ui = @import("nanoui").ui;
const App = @import("app.zig");
const view_zig = @import("view.zig");
const theme = view_zig.theme;

const padding = 16;

pub fn view(app: *App, c: *ui.Context, width: f32, beside: bool) void {
    const box = ui.div(c).w(width).h(c.size.h).column().bg(theme.surface).occlude();
    defer box.end();
    if (!beside) c.node(box.index).style.absolute = true;

    {
        const bar = ui.div(c).row().wFull().itemsCenter().pl(padding).pr(8).pt(8);
        defer bar.end();
        const title = ui.div(c).grow();
        ui.text(c, "Visuals", .{ .size = 16, .weight = .bold });
        title.end();
        if (view_zig.iconButton(c, "xmark", "Close the sidebar")) app.sidebar = false;
    }
    tabs(app, c, width);

    const inner = width - 2 * padding;
    ui.key(c, @tagName(app.tab));
    const content = ui.div(c).column().wFull().grow().px(padding).pt(14).pb(14).gap(10);
    if (app.tab != .compile) c.node(content.index).style.scroll = true;
    switch (app.tab) {
        .layers => layers(app, c, inner),
        .gallery => galleryTab(app, c, inner),
        .registry => registry(app, c, inner),
        .compile => compile(app, c, inner),
    }
    content.end();
    status(app, c, inner);
}

const tab_names = [_]struct { App.Tab, []const u8 }{
    .{ .gallery, "Gallery" }, .{ .registry, "OCI" }, .{ .compile, "Compile" }, .{ .layers, "Layers" },
};

fn tabs(app: *App, c: *ui.Context, width: f32) void {
    const bar = ui.div(c).row().wFull().px(padding).pt(8);
    defer bar.end();
    const each = (width - 2 * padding) / tab_names.len;
    for (tab_names) |entry| {
        const tab, const name = entry;
        const current = app.tab == tab;
        const item = ui.div(c).w(each).column().itemsCenter().gap(6).pt(6).control();
        defer item.end();
        c.addA11y(item.index, .radio_button, name, "", current, true);
        ui.text(c, name, .{ .size = 13, .weight = if (current) .semibold else .regular, .color = if (current) theme.text else theme.muted });
        const line = ui.div(c).wFull().h(2).bg(if (current) theme.accent else theme.border);
        line.end();
        if (item.clicked()) {
            app.tab = tab;
            if (tab == .compile and app.source.text().len == 0) editGallery(app, 0);
        }
    }
}

/// Opens a gallery component's source, to replace it if it is on the stage.
fn editGallery(app: *App, index: usize) void {
    var id: u32 = 0;
    for (app.layers.items) |layer| {
        if (std.meta.eql(layer.visual.origin, .{ .gallery = @intCast(index) })) id = layer.visual.id;
        if (layer.effect) |effect| if (std.meta.eql(effect.origin, .{ .gallery = @intCast(index) })) {
            id = effect.id;
        };
    }
    app.openSource(id, index);
}

fn note(c: *ui.Context, str: []const u8) void {
    ui.text(c, str, .{ .size = 12.5, .color = theme.muted, .wrap = true, .leading = 1.25 });
}

fn galleryTab(app: *App, c: *ui.Context, width: f32) void {
    note(c, "Drag one onto the stage, or click it. You can also drop your own .wasm component anywhere on the stage.");
    for (App.gallery, 0..) |item, i| {
        ui.keyInt(c, i);
        const card = ui.div(c).w(width).column().gap(4).px(12).py(10).rounded(10).border(theme.border).hover(theme.surface_hover).control();
        defer card.end();
        c.addA11y(card.index, .button, item.title, "", false, true);
        const line = ui.div(c).row().wFull().justifyBetween().gap(8);
        ui.text(c, item.title, .{ .size = 14, .weight = .semibold });
        if (item.effect) ui.text(c, "effect", .{ .size = 12, .color = theme.accent });
        line.end();
        note(c, item.summary);
        const drag = ui.dragSource(c, card.index, i);
        if (drag.interaction.clicked and !drag.released) {
            c.changed = true;
            app.addGallery(i);
        }
    }
    if (ui.button(c, "Choose a .wasm file", .{ .width = .{ .px = width } }).clicked) app.send(.{ .pick_file = .{} });
}

fn registry(app: *App, c: *ui.Context, width: f32) void {
    note(c, "Load a component from an OCI registry.");
    const field = ui.textField(c, &app.reference, .{ .placeholder = "ghcr.io/owner/component:1.0", .width = .{ .px = width }, .size = 13 });
    const button = ui.button(c, "Load", .{ .variant = .primary, .width = .{ .px = width } });
    if (field.submitted or button.clicked) app.addRegistry();
    note(c, "Most registries, GHCR among them, do not let web pages download from them. This site keeps copies of some components from GHCR. Other registries work if they allow it.");
    note(c, "The component has to export wazig:visual/source or knots:visual/source.");
}

fn compile(app: *App, c: *ui.Context, width: f32) void {
    const editing = app.find(app.editing);
    if (editing) |visual| {
        note(c, c.print("Compiling replaces {s} on the stage.", .{visual.info.title}));
    } else note(c, "Compiling adds a new layer.");

    editor(app, c, width);
    errors(app, c, width);

    const compiler = &app.compiler;
    switch (compiler.state) {
        .idle => {
            if (ui.button(c, "Compile", .{ .variant = .primary, .width = .{ .px = width } }).clicked) app.compile();
            if (!compiler.automatic) {
                note(c, "The first time, this downloads wazigi: the compiler itself, about 9 MB. It then runs in your browser.");
            } else if (compiler.milliseconds > 0 and compiler.errors.items.len == 0) {
                note(c, c.print("Compiled in {d} ms. Changes compile as you type.", .{compiler.milliseconds}));
            }
        },
        .downloading => {
            ui.progress(c, compiler.progress, .{ .px = width });
            note(c, c.print("Downloading the compiler: {d:.0}%", .{compiler.progress * 100}));
        },
        .compiling => note(c, "Compiling…"),
        .unavailable => note(c, "This build of the site does not include the compiler."),
    }

    if (compiler.changed_at) |at| {
        const wait = at + App.compile_delay - c.time;
        if (wait <= 0) app.compile() else c.frameIn(@floatCast(wait));
    }
}

fn editor(app: *App, c: *ui.Context, width: f32) void {
    const box = ui.div(c).w(width).grow().rounded(8).border(theme.border).bg(theme.background).p(8).clip();
    defer box.end();
    const scroll = ui.div(c).sizeFull().scrollY();
    const id = scroll.id();
    const before = app.source.text().len;
    const result = ui.textArea(c, &app.source, .{ .size = 11.5, .min_lines = 3, .max_lines = 255, .submit_on_return = false, .placeholder = "Loading the source…" });
    scroll.end();
    if (result.changed and before > 0) {
        app.compiler.changed_at = if (app.compiler.automatic) c.time else null;
    }
    // The area is as tall as its text, so this keeps the caret in view.
    if (result.changed or c.input.key != null or c.input.ops.len > 0) if (c.focused_text) |focused| if (c.rects.get(id)) |r| {
        const top = focused.caret_rect.y - r.y;
        const at = ui.scrollOffset(c, id, .y);
        if (top < 0) c.setScroll(id, .y, at + top);
        if (top + focused.caret_rect.h > r.h) c.setScroll(id, .y, at + top + focused.caret_rect.h - r.h);
    };
}

fn errors(app: *App, c: *ui.Context, width: f32) void {
    const text = app.compiler.errors.items;
    if (text.len == 0) return;
    const box = ui.div(c).w(width).maxH(150).rounded(8).border(theme.danger.alpha(0.5)).bg(theme.danger.alpha(0.08)).p(8).scrollY();
    defer box.end();
    c.node(box.index).style.selectable = true;
    var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text, "\n"), '\n');
    // Wrapping would drop the indentation that puts ^ below its column.
    while (lines.next()) |line| ui.text(c, if (line.len > 0) line else " ", .{ .size = 11.5, .wrap = !std.mem.startsWith(u8, line, " ") });
}

fn layers(app: *App, c: *ui.Context, width: f32) void {
    if (app.layers.items.len == 0) return note(c, "Nothing is on the stage. Add something from the gallery.");
    note(c, "The first is on top. Effects apply to the selected layer.");
    var remove: ?usize = null;
    var remove_effect: ?usize = null;
    var move: ?struct { usize, bool } = null;
    var i = app.layers.items.len;
    while (i > 0) {
        i -= 1;
        const layer = &app.layers.items[i];
        const selected = app.selected == i;
        ui.keyInt(c, layer.visual.id);
        const card = ui.div(c).w(width).column().gap(6).px(12).py(10).rounded(10).border(if (selected) theme.accent else theme.border).hover(theme.surface_hover);
        defer card.end();
        c.addA11y(card.index, .radio_button, layer.visual.info.title, "", selected, true);
        {
            const line = ui.div(c).row().wFull().itemsCenter();
            defer line.end();
            const name = ui.div(c).grow();
            ui.text(c, layer.visual.info.title, .{ .size = 14, .weight = .semibold, .truncate = .ellipsis });
            name.end();
            if (i + 1 < app.layers.items.len and view_zig.iconButton(c, "chevron.up", "Move up")) move = .{ i, true };
            if (i > 0 and view_zig.iconButton(c, "chevron.down", "Move down")) move = .{ i, false };
            if (view_zig.iconButton(c, "trash", "Remove")) remove = i;
        }
        note(c, c.print("{s}, {d:.1} KB", .{ originName(layer.visual.origin), @as(f32, @floatFromInt(layer.visual.info.size)) / 1000 }));
        {
            const line = ui.div(c).row().wFull().itemsCenter().gap(10);
            defer line.end();
            ui.text(c, "Opacity", .{ .size = 12, .color = theme.muted });
            if (ui.slider(c, &layer.opacity, .{ .width = .{ .px = width - 100 }, .label = "Opacity" })) app.stale = true;
        }
        if (layer.effect) |*effect| {
            const line = ui.div(c).row().wFull().itemsCenter();
            defer line.end();
            const name = ui.div(c).grow();
            ui.text(c, c.print("+ {s}", .{effect.info.title}), .{ .size = 13, .color = theme.accent, .truncate = .ellipsis });
            name.end();
            if (view_zig.iconButton(c, "xmark", "Remove the effect")) remove_effect = i;
        }
        switch (layer.visual.origin) {
            .gallery => |index| if (ui.button(c, "Edit the source", .{ .size = 12 }).clicked) {
                app.openSource(layer.visual.id, index);
                app.tab = .compile;
            },
            else => {},
        }
        if (card.clicked()) app.selected = i;
    }
    if (move) |m| app.moveLayer(m[0], m[1]) else if (remove_effect) |index| app.removeEffect(index) else if (remove) |index| app.removeLayer(index);
    if (move != null or remove != null or remove_effect != null) c.changed = true;
}

fn originName(origin: App.Origin) []const u8 {
    return switch (origin) {
        .gallery => "From the gallery",
        .registry => "From a registry",
        .file => "From a file",
        .compiled => "Compiled here",
    };
}

fn status(app: *App, c: *ui.Context, width: f32) void {
    if (app.status.text.items.len == 0) return;
    const box = ui.div(c).wFull().px(padding).py(10).bg(theme.background.alpha(0.5));
    defer box.end();
    const inner = ui.div(c).w(width);
    defer inner.end();
    ui.text(c, app.status.text.items, .{ .size = 12.5, .wrap = true, .max_lines = 5, .color = if (app.status.kind == .problem) theme.danger else theme.muted });
}
