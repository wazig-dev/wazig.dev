//! The demo's state and what can be done to it. The page around it is only
//! reached through `Command`s, so that the tests can stand in for it.
const std = @import("std");
const ui = @import("nanoui").ui;
const frame = @import("frame.zig");

pub const App = @This();

/// What the page is asked to do.
pub const Command = union(enum) {
    /// Load a component, then answer with `loaded` or `failed`.
    load_gallery: struct { id: u32, name: []const u8 },
    load_registry: struct { id: u32, reference: []const u8 },
    /// Compile, load what comes out, then answer in the same way.
    compile: struct { id: u32, source: []const u8 },
    /// Let the visitor choose .wasm files.
    pick_file: struct {},
    unload: struct { id: u32 },
    /// Answer with `opened`: a gallery component's source.
    open_source: struct { id: u32, name: []const u8 },
    /// Answer with `frame`.
    tick: Tick,
    /// Something a screen reader should say.
    announce: struct { text: []const u8 },
    /// The part of the canvas, from the left, where the page may scroll.
    layout: struct { stage_width: f32, sidebar_open: bool },
};

pub const Tick = struct {
    time: f32,
    delta: f32,
    width: u32,
    height: u32,
    pointer_x: f32,
    pointer_y: f32,
    pointer_down: bool,
    layers: []const TickLayer,
};

pub const TickLayer = struct {
    id: u32,
    params: []const f32,
    /// 0 without one.
    effect: u32,
    effect_params: []const f32,
};

/// What a component says about itself.
pub const Info = struct {
    name: []const u8,
    title: []const u8,
    summary: []const u8,
    effect: bool,
    /// Whether it draws a picture, which fills the stage, and not shapes.
    pixels: bool = false,
    size: u32,
    params: []const Param,
};

pub const Param = struct { name: []const u8, min: f32, max: f32, default: f32, step: f32 };

pub const GalleryItem = struct { name: []const u8, title: []const u8, summary: []const u8, effect: bool = false };

pub const gallery = [_]GalleryItem{
    .{ .name = "electric", .title = "Electric wazig", .summary = "Arcs that jump along the letters" },
    .{ .name = "harmonograph", .title = "Harmonograph", .summary = "Looping ribbons" },
    .{ .name = "plasma", .title = "Plasma", .summary = "Glowing blobs that merge" },
    .{ .name = "kaleidoscope", .title = "Kaleidoscope", .summary = "Repeats the selected visual in a circle", .effect = true },
    .{ .name = "prism", .title = "Prism", .summary = "Splits the selected visual into colors", .effect = true },
};

pub const Origin = union(enum) { gallery: u8, registry, file, compiled };

/// A component that is running.
pub const Visual = struct {
    id: u32,
    origin: Origin,
    info: Info,
    values: []f32,
    arena: std.heap.ArenaAllocator,

    fn init(gpa: std.mem.Allocator, id: u32, origin: Origin, info: Info) !Visual {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena_state.deinit();
        const arena = arena_state.allocator();
        const params = try arena.dupe(Param, info.params[0..@min(info.params.len, max_params)]);
        const values = try arena.alloc(f32, params.len);
        for (params, values) |*p, *value| {
            p.name = try arena.dupe(u8, p.name);
            if (!std.math.isFinite(p.min)) p.min = 0;
            if (!std.math.isFinite(p.max) or p.max <= p.min) p.max = p.min + 1;
            if (!std.math.isFinite(p.default)) p.default = p.min;
            p.default = std.math.clamp(p.default, p.min, p.max);
            value.* = p.default;
        }
        return .{
            .id = id,
            .origin = origin,
            .info = .{
                .name = try arena.dupe(u8, info.name),
                .title = try arena.dupe(u8, if (info.title.len > 0) info.title else "Untitled"),
                .summary = try arena.dupe(u8, info.summary),
                .effect = info.effect,
                .pixels = info.pixels,
                .size = info.size,
                .params = params,
            },
            .values = values,
            .arena = arena_state,
        };
    }

    fn deinit(v: *Visual) void {
        v.arena.deinit();
    }

    pub fn reset(v: *Visual) void {
        for (v.info.params, v.values) |p, *value| value.* = p.default;
    }

    /// Keeps the settings of the version this one replaces.
    fn inherit(v: *Visual, old: *const Visual) void {
        for (v.info.params, v.values) |p, *value| for (old.info.params, old.values) |q, before| {
            if (std.mem.eql(u8, p.name, q.name) and before != q.default) value.* = std.math.clamp(before, p.min, p.max);
        };
    }
};

pub const Layer = struct {
    visual: Visual,
    effect: ?Visual = null,
    opacity: f32 = 1,
    picture: frame.Picture = .{},
};

const Pending = struct { id: u32, origin: Origin, label: []const u8, replaces: u32 = 0 };

pub const Tab = enum { layers, gallery, registry, compile };

pub const Compiler = struct {
    state: State = .idle,
    /// How much is downloaded, from 0 to 1.
    progress: f32 = 0,
    /// Errors in the source, as the compiler wrote them.
    errors: std.ArrayList(u8) = .empty,
    /// Compile a moment after the last change. On once the visitor has
    /// compiled something, since only then is the compiler here.
    automatic: bool = false,
    changed_at: ?f64 = null,
    /// Of the source as it was last looked at.
    source_hash: u64 = 0,
    milliseconds: u32 = 0,

    pub const State = enum { idle, downloading, compiling, unavailable };
};

pub const Status = struct {
    text: std.ArrayList(u8) = .empty,
    kind: enum { info, problem } = .info,
};

pub const max_layers = 6;
pub const max_params = 12;
pub const compile_delay = 0.6;

gpa: std.mem.Allocator,
context: *anyopaque,
send_fn: *const fn (context: *anyopaque, command: Command) void,

layers: std.ArrayList(Layer) = .empty,
selected: usize = 0,
pending: std.ArrayList(Pending) = .empty,
last_id: u32 = 0,
status: Status = .{},

playing: bool = true,
visible: bool = true,
/// A frame was asked for and has not come yet.
waiting: bool = false,
/// The picture is out of date even if time stands still.
stale: bool = true,
clock: f32 = 0,
ticked_at: f64 = 0,

sidebar: ?bool = null,
controls: bool = true,
tab: Tab = .gallery,
dropping: bool = false,
sent_layout: ?struct { f32, bool } = null,

reference: ui.TextBuffer = .{},
source: ui.TextBuffer = .{},
compiler: Compiler = .{},
/// The component that compiling replaces; 0 adds a new one.
editing: u32 = 0,

pub fn init(gpa: std.mem.Allocator, context: anytype, comptime send_fn: fn (@TypeOf(context), Command) void) App {
    return .{
        .gpa = gpa,
        .context = @ptrCast(context),
        .send_fn = struct {
            fn call(erased: *anyopaque, command: Command) void {
                send_fn(@ptrCast(@alignCast(erased)), command);
            }
        }.call,
    };
}

pub fn deinit(app: *App) void {
    for (app.layers.items) |*layer| app.freeLayer(layer);
    app.layers.deinit(app.gpa);
    for (app.pending.items) |p| app.gpa.free(p.label);
    app.pending.deinit(app.gpa);
    app.status.text.deinit(app.gpa);
    app.compiler.errors.deinit(app.gpa);
    app.reference.deinit();
    app.source.deinit();
}

pub fn send(app: *App, command: Command) void {
    app.send_fn(app.context, command);
}

pub fn say(app: *App, comptime fmt: []const u8, args: anytype) void {
    app.report(.info, fmt, args);
}

pub fn problem(app: *App, comptime fmt: []const u8, args: anytype) void {
    app.report(.problem, fmt, args);
}

fn report(app: *App, kind: @FieldType(Status, "kind"), comptime fmt: []const u8, args: anytype) void {
    app.status.text.clearRetainingCapacity();
    app.status.text.print(app.gpa, fmt, args) catch return;
    app.status.kind = kind;
    app.send(.{ .announce = .{ .text = app.status.text.items } });
}

// Adding components.

/// Expects a component to arrive, and returns the id it will have.
pub fn expect(app: *App, origin: Origin, label: []const u8, replaces: u32) !u32 {
    const owned = try app.gpa.dupe(u8, label);
    errdefer app.gpa.free(owned);
    app.last_id += 1;
    try app.pending.append(app.gpa, .{ .id = app.last_id, .origin = origin, .label = owned, .replaces = replaces });
    return app.last_id;
}

pub fn addGallery(app: *App, index: usize) void {
    const item = gallery[index];
    const id = app.expect(.{ .gallery = @intCast(index) }, item.title, 0) catch return;
    app.send(.{ .load_gallery = .{ .id = id, .name = item.name } });
}

pub fn addRegistry(app: *App) void {
    const reference = std.mem.trim(u8, app.reference.text(), " \t\r\n");
    if (reference.len == 0) return app.problem("Enter a reference, such as ghcr.io/owner/component:1.0", .{});
    const id = app.expect(.registry, reference, 0) catch return;
    app.say("Loading {s}", .{reference});
    app.send(.{ .load_registry = .{ .id = id, .reference = reference } });
}

/// Changes made while it is busy stay noted, and compile after that.
pub fn compile(app: *App) void {
    if (app.compiler.state != .idle) return;
    // What was compiled last is still being loaded, and takes the place of
    // the one that this would replace.
    for (app.pending.items) |p| if (p.origin == .compiled) return;
    app.compiler.changed_at = null;
    app.compiler.errors.clearRetainingCapacity();
    const id = app.expect(.compiled, "The compiled component", app.editing) catch return;
    app.compiler.state = .compiling;
    app.send(.{ .compile = .{ .id = id, .source = app.source.text() } });
}

/// Puts a gallery component's source in the editor. Compiling then replaces
/// the one with this id.
pub fn openSource(app: *App, id: u32, index: usize) void {
    app.send(.{ .open_source = .{ .id = id, .name = gallery[index].name } });
}

fn takePending(app: *App, id: u32) ?Pending {
    for (app.pending.items, 0..) |p, i| if (p.id == id) return app.pending.orderedRemove(i);
    return null;
}

/// A component is running, and this is what it says about itself.
pub fn loaded(app: *App, id: u32, info: Info) !void {
    const expected = app.takePending(id) orelse return app.send(.{ .unload = .{ .id = id } });
    defer app.gpa.free(expected.label);
    app.stale = true;
    if (expected.origin == .compiled) app.compiler.automatic = true;

    var visual: Visual = try .init(app.gpa, id, expected.origin, info);
    if (app.find(expected.replaces)) |old| if (old.info.effect == info.effect) {
        visual.inherit(old);
        app.send(.{ .unload = .{ .id = old.id } });
        old.deinit();
        old.* = visual;
        if (app.editing == expected.replaces) app.editing = id;
        return;
    };

    app.place(visual) catch |err| {
        visual.deinit();
        app.send(.{ .unload = .{ .id = id } });
        switch (err) {
            error.NothingBelow => app.problem("{s} changes another visual. Add one of those first.", .{expected.label}),
            error.TooManyLayers => app.problem("That is as many layers as fit. Remove one first.", .{}),
            error.OutOfMemory => app.problem("There is not enough memory for {s}.", .{expected.label}),
        }
        return;
    };
    if (expected.origin == .compiled) app.editing = id;
    app.say("Added {s}", .{visual.info.title});
}

fn place(app: *App, visual: Visual) !void {
    if (visual.info.effect) {
        if (app.layers.items.len == 0) return error.NothingBelow;
        const layer = &app.layers.items[app.selected];
        if (layer.effect) |*old| app.discard(old);
        layer.effect = visual;
        return;
    }
    if (app.layers.items.len == max_layers) return error.TooManyLayers;
    // A picture would hide what is below it, so it becomes the backdrop.
    const index = if (visual.info.pixels) 0 else app.layers.items.len;
    try app.layers.insert(app.gpa, index, .{ .visual = visual });
    app.selected = index;
}

/// A component could not be loaded, or it stopped working.
pub fn failed(app: *App, id: u32, message: []const u8) void {
    app.stale = true;
    if (app.takePending(id)) |p| {
        defer app.gpa.free(p.label);
        app.problem("{s}: {s}", .{ p.label, message });
        return;
    }
    for (app.layers.items, 0..) |*layer, i| {
        if (layer.visual.id == id) {
            app.problem("{s} was removed. {s}", .{ layer.visual.info.title, message });
            return app.removeLayer(i);
        }
        if (layer.effect) |*effect| if (effect.id == id) {
            app.problem("{s} was removed. {s}", .{ effect.info.title, message });
            return app.removeEffect(i);
        };
    }
}

// The compiler.

pub fn compiled(app: *App, milliseconds: u32) void {
    app.compiler.state = .idle;
    app.compiler.milliseconds = milliseconds;
}

/// The source has errors. What runs now keeps running.
pub fn compileFailed(app: *App, id: u32, errors: []const u8) void {
    app.compiler.state = .idle;
    app.compiler.automatic = true;
    if (app.takePending(id)) |p| app.gpa.free(p.label);
    app.compiler.errors.clearRetainingCapacity();
    app.compiler.errors.appendSlice(app.gpa, errors) catch {};
    app.send(.{ .announce = .{ .text = "The source has errors" } });
}

/// Notices when the visitor changed the source. The text fields' own signal
/// is missing for some kinds of input in browsers.
pub fn watchSource(app: *App, now: f64) void {
    const hash = std.hash.Wyhash.hash(0, app.source.text());
    if (hash == app.compiler.source_hash) return;
    app.compiler.source_hash = hash;
    if (app.compiler.automatic or app.compiler.state != .idle) app.compiler.changed_at = now;
}

pub fn opened(app: *App, id: u32, source: []const u8) void {
    app.source.set(source);
    app.source.want_caret = 0;
    app.compiler.source_hash = std.hash.Wyhash.hash(0, source);
    app.compiler.errors.clearRetainingCapacity();
    app.compiler.changed_at = null;
    app.editing = if (app.find(id) != null) id else 0;
}

// Changing what is there.

pub fn find(app: *App, id: u32) ?*Visual {
    if (id == 0) return null;
    for (app.layers.items) |*layer| {
        if (layer.visual.id == id) return &layer.visual;
        if (layer.effect) |*effect| if (effect.id == id) return effect;
    }
    return null;
}

pub fn selectedLayer(app: *App) ?*Layer {
    return if (app.selected < app.layers.items.len) &app.layers.items[app.selected] else null;
}

pub fn removeLayer(app: *App, index: usize) void {
    var layer = app.layers.orderedRemove(index);
    app.discard(&layer.visual);
    if (layer.effect) |*effect| app.discard(effect);
    layer.picture.deinit(app.gpa);
    if (app.selected > index or app.selected == app.layers.items.len) app.selected -|= 1;
    app.stale = true;
}

pub fn removeEffect(app: *App, index: usize) void {
    const layer = &app.layers.items[index];
    if (layer.effect) |*effect| app.discard(effect);
    layer.effect = null;
    app.stale = true;
}

/// Moves a layer up or down the stack, and keeps it selected.
pub fn moveLayer(app: *App, index: usize, up: bool) void {
    const items = app.layers.items;
    if (if (up) index + 1 >= items.len else index == 0) return;
    const other = if (up) index + 1 else index - 1;
    std.mem.swap(Layer, &items[index], &items[other]);
    app.selected = other;
}

fn discard(app: *App, visual: *Visual) void {
    if (app.editing == visual.id) app.editing = 0;
    app.send(.{ .unload = .{ .id = visual.id } });
    visual.deinit();
}

fn freeLayer(app: *App, layer: *Layer) void {
    layer.visual.deinit();
    if (layer.effect) |*effect| effect.deinit();
    layer.picture.deinit(app.gpa);
}

// Frames.

/// Asks for the next frame, if it would look different from this one.
pub fn tick(app: *App, arena: std.mem.Allocator, now: f64, size: ui.Size, pointer: ?ui.Point, pressed: bool) void {
    if (app.waiting or !app.visible or app.layers.items.len == 0 or !(app.playing or app.stale)) return;
    const delta: f32 = if (app.playing) @floatCast(std.math.clamp(now - app.ticked_at, 0, 0.1)) else 0;
    app.ticked_at = now;
    app.clock += delta;

    const list = arena.alloc(TickLayer, app.layers.items.len) catch return;
    for (app.layers.items, list) |*layer, *out| out.* = .{
        .id = layer.visual.id,
        .params = layer.visual.values,
        .effect = if (layer.effect) |effect| effect.id else 0,
        .effect_params = if (layer.effect) |effect| effect.values else &.{},
    };
    app.waiting = true;
    app.stale = false;
    const at: ui.Point = pointer orelse .{ .x = -1, .y = -1 };
    app.send(.{ .tick = .{
        .time = app.clock,
        .delta = delta,
        .width = @intFromFloat(@max(1, size.w)),
        .height = @intFromFloat(@max(1, size.h)),
        .pointer_x = at.x,
        .pointer_y = at.y,
        .pointer_down = pressed and pointer != null,
        .layers = list,
    } });
}

pub fn takeFrame(app: *App, bytes: []const u8) !void {
    app.waiting = false;
    var reader: frame.Reader = try .init(bytes);
    while (try reader.next()) |part| for (app.layers.items) |*layer| {
        if (layer.visual.id == part.id) try layer.picture.set(app.gpa, part);
    };
}

const testing = std.testing;

/// Stands in for the page: keeps the names of what it was asked, and the
/// last tick.
pub const TestPage = struct {
    log: std.ArrayList(u8) = .empty,
    ticks: usize = 0,
    last_tick_layers: usize = 0,

    pub fn send(page: *TestPage, command: Command) void {
        switch (command) {
            .tick => |t| {
                page.ticks += 1;
                page.last_tick_layers = t.layers.len;
            },
            .announce, .layout => {},
            inline else => |value, tag| {
                const id = if (@hasField(@TypeOf(value), "id")) value.id else 0;
                page.log.print(testing.allocator, "{t} {d}; ", .{ tag, id }) catch unreachable;
            },
        }
    }

    pub fn expectLog(page: *TestPage, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, page.log.items);
        page.log.clearRetainingCapacity();
    }

    pub fn deinit(page: *TestPage) void {
        page.log.deinit(testing.allocator);
    }
};

pub fn testInfo(title: []const u8, effect: bool) Info {
    return .{ .name = title, .title = title, .summary = "", .effect = effect, .size = 1, .params = &.{
        .{ .name = "Hue", .min = 0, .max = 1, .default = 0.5, .step = 0 },
        .{ .name = "Size", .min = 1, .max = 9, .default = 4, .step = 1 },
    } };
}

test "compiling replaces the edited component and keeps its settings" {
    var page: TestPage = .{};
    defer page.deinit();
    var app: App = .init(testing.allocator, &page, TestPage.send);
    defer app.deinit();
    app.addGallery(0);
    try app.loaded(1, testInfo("A", false));
    app.layers.items[0].visual.values[0] = 0.9;
    app.opened(1, "source");
    try page.expectLog("load_gallery 1; ");

    app.compile();
    app.source.set("changed meanwhile");
    app.watchSource(1);
    app.compile(); // one at a time
    try page.expectLog("compile 2; ");
    try testing.expectEqual(1, app.compiler.changed_at);
    app.compiled(70);
    app.compile(); // nor before the last one runs
    try page.expectLog("");
    var changed = testInfo("A2", false);
    changed.params = changed.params[0..1];
    try app.loaded(2, changed);
    try page.expectLog("unload 1; ");
    try testing.expectEqual(1, app.layers.items.len);
    try testing.expectEqual(0.9, app.layers.items[0].visual.values[0]);
    try testing.expectEqual(2, app.editing);

    app.compile();
    app.compileFailed(3, "main.zig:1:1: error");
    try testing.expectEqualStrings("A2", app.layers.items[0].visual.info.title);
    try testing.expectEqualStrings("main.zig:1:1: error", app.compiler.errors.items);
    try testing.expectEqual(0, app.pending.items.len);

    // Without the layer it came from, the next one is a new layer.
    app.removeLayer(0);
    app.compile();
    try app.loaded(4, testInfo("A3", false));
    try testing.expectEqual(1, app.layers.items.len);
    try testing.expectEqual(4, app.editing);
}

test "a compiled component that fails to load does not lose newer edits" {
    var page: TestPage = .{};
    defer page.deinit();
    var app: App = .init(testing.allocator, &page, TestPage.send);
    defer app.deinit();
    app.compiler.automatic = true;
    app.compile();
    app.compiled(70);
    app.source.set("newer");
    app.watchSource(5);
    app.failed(1, "It crashed");
    try testing.expectEqual(5, app.compiler.changed_at);
    app.compile();
    try page.expectLog("compile 1; compile 2; ");
}

test "effects need a visual, and go with it" {
    var page: TestPage = .{};
    defer page.deinit();
    var app: App = .init(testing.allocator, &page, TestPage.send);
    defer app.deinit();
    app.addGallery(3);
    try app.loaded(1, testInfo("Effect", true));
    try testing.expectEqual(.problem, app.status.kind);
    try page.expectLog("load_gallery 1; unload 1; ");

    app.addGallery(0);
    try app.loaded(2, testInfo("Visual", false));
    app.addGallery(3);
    try app.loaded(3, testInfo("Effect", true));
    app.addGallery(4);
    try app.loaded(4, testInfo("Other effect", true));
    try testing.expectEqual(4, app.layers.items[0].effect.?.id);
    app.failed(2, "It crashed");
    try testing.expectEqual(0, app.layers.items.len);
    try page.expectLog("load_gallery 2; load_gallery 3; load_gallery 4; unload 3; unload 2; unload 4; ");
    try testing.expect(std.mem.indexOf(u8, app.status.text.items, "It crashed") != null);
}

test "a picture goes below the shapes" {
    var page: TestPage = .{};
    defer page.deinit();
    var app: App = .init(testing.allocator, &page, TestPage.send);
    defer app.deinit();
    app.addGallery(0);
    try app.loaded(1, testInfo("Letters", false));
    app.addGallery(2);
    var info = testInfo("Plasma", false);
    info.pixels = true;
    try app.loaded(2, info);
    try testing.expectEqualStrings("Plasma", app.layers.items[0].visual.info.title);
    try testing.expectEqual(0, app.selected);
}

test "the selection stays on a layer that exists" {
    var page: TestPage = .{};
    defer page.deinit();
    var app: App = .init(testing.allocator, &page, TestPage.send);
    defer app.deinit();
    for (0..max_layers + 1) |i| {
        app.addGallery(0);
        try app.loaded(@intCast(i + 1), testInfo("V", false));
    }
    try testing.expectEqual(max_layers, app.layers.items.len);
    try testing.expectEqual(max_layers - 1, app.selected);
    app.moveLayer(app.selected, true);
    try testing.expectEqual(max_layers - 1, app.selected);
    app.moveLayer(app.selected, false);
    try testing.expectEqual(max_layers - 2, app.selected);
    app.removeLayer(0);
    try testing.expectEqual(max_layers - 3, app.selected);
    while (app.layers.items.len > 0) app.removeLayer(app.layers.items.len - 1);
    try testing.expectEqual(0, app.selected);
    try testing.expectEqual(null, app.selectedLayer());
}

test "a paused picture is drawn again only when something changed" {
    var page: TestPage = .{};
    defer page.deinit();
    var app: App = .init(testing.allocator, &page, TestPage.send);
    defer app.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    app.playing = false;
    app.addGallery(0);
    try app.loaded(1, testInfo("V", false));

    app.tick(arena, 1, .{ .w = 10, .h = 10 }, null, false);
    app.tick(arena, 2, .{ .w = 10, .h = 10 }, null, false);
    try testing.expectEqual(1, page.ticks);
    try app.takeFrame(&@as([16]u8, @splat(0)));
    app.tick(arena, 3, .{ .w = 10, .h = 10 }, null, false);
    try testing.expectEqual(1, page.ticks);
    app.stale = true;
    app.tick(arena, 4, .{ .w = 10, .h = 10 }, null, false);
    try testing.expectEqual(2, page.ticks);
    try testing.expectEqual(0, app.clock);
}

test "numbers a component makes up do no harm" {
    var visual: Visual = try .init(testing.allocator, 1, .file, .{ .name = "", .title = "", .summary = "", .effect = false, .size = 0, .params = &.{
        .{ .name = "a", .min = std.math.nan(f32), .max = std.math.inf(f32), .default = std.math.nan(f32), .step = 0 },
        .{ .name = "b", .min = 5, .max = 2, .default = 100, .step = -1 },
    } });
    defer visual.deinit();
    for (visual.info.params, visual.values) |p, value| {
        try testing.expect(p.max > p.min and value >= p.min and value <= p.max);
    }
}
