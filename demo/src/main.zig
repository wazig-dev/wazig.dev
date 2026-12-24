//! The demo as a WebAssembly program: connects the app to the page. What the
//! page does is in `web/main.js`.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const rpc = nanoui.web.rpc;
const App = @import("app.zig");
const view = @import("view.zig");

/// What the page offers to the app.
const Page = struct {
    send: *const fn (App.Command) void,
};

/// What the app offers to the page, as `runtime.rpc.Demo`.
const Demo = struct {
    app: *App,

    /// Expects the visual that the demo begins with, and returns its id.
    pub fn start(demo: *Demo) !u32 {
        return demo.app.expect(.{ .gallery = 0 }, App.gallery[0].title, 0);
    }

    /// Expects a component from a file, and returns its id.
    pub fn expectFile(demo: *Demo, name: []const u8) !u32 {
        return demo.app.expect(.file, name, 0);
    }

    pub fn loaded(demo: *Demo, id: u32, info: App.Info) !void {
        try demo.app.loaded(id, info);
    }

    pub fn failed(demo: *Demo, id: u32, message: []const u8) void {
        demo.app.failed(id, message);
    }

    pub fn frame(demo: *Demo, bytes: rpc.Bytes) !void {
        try demo.app.takeFrame(bytes.data);
    }

    pub fn opened(demo: *Demo, id: u32, source: []const u8) void {
        demo.app.opened(id, source);
    }

    pub fn openFailed(demo: *Demo, message: []const u8) void {
        demo.app.problem("The source could not be loaded. {s}", .{message});
    }

    pub fn compiled(demo: *Demo, milliseconds: u32) void {
        demo.app.compiled(milliseconds);
    }

    pub fn compileFailed(demo: *Demo, id: u32, errors: []const u8) void {
        demo.app.compileFailed(id, errors);
    }

    /// How much of the compiler is here, from 0 to 1.
    pub fn compilerProgress(demo: *Demo, progress: f32) void {
        demo.app.compiler.state = if (progress < 1) .downloading else .compiling;
        demo.app.compiler.progress = progress;
    }

    pub fn compilerUnavailable(demo: *Demo) void {
        demo.app.compiler.state = .unavailable;
    }

    pub fn setPlaying(demo: *Demo, playing: bool) void {
        demo.app.playing = playing;
    }

    /// Whether anyone can see the canvas.
    pub fn setVisible(demo: *Demo, visible: bool) void {
        demo.app.visible = visible;
    }

    /// Whether a file is being dragged over the canvas.
    pub fn setDropping(demo: *Demo, dropping: bool) void {
        demo.app.dropping = dropping;
    }

    /// The controls on the canvas and where they are: for the browser tests.
    pub fn controls(_: *Demo, call: *rpc.Call) ![]const Control {
        const surface = nanoui.web.active orelse return &.{};
        const c = &surface.ctx;
        var list: std.ArrayList(Control) = .empty;
        for (c.a11y_items.items) |item| {
            const r = c.rects.get(item.id) orelse continue;
            try list.append(call.arena, .{ .label = item.label, .value = item.value, .selected = item.selected, .x = r.x, .y = r.y, .width = r.w, .height = r.h });
        }
        return list.items;
    }

    /// What is on the stage: for the browser tests.
    pub fn state(demo: *Demo, call: *rpc.Call) !State {
        const app = demo.app;
        const layers = try call.arena.alloc(State.Layer, app.layers.items.len);
        for (app.layers.items, layers) |layer, *out| out.* = .{
            .title = layer.visual.info.title,
            .effect = if (layer.effect) |effect| effect.info.title else "",
            .values = layer.visual.values,
            .picture = @tagName(layer.picture.kind),
            .shapes = @intCast(layer.picture.shapes.items.len),
        };
        return .{
            .layers = layers,
            .selected = @intCast(app.selected),
            .pending = @intCast(app.pending.items.len),
            .playing = app.playing,
            .clock = app.clock,
            .status = app.status.text.items,
            .problem = app.status.kind == .problem,
            .compiler = @tagName(app.compiler.state),
            .milliseconds = app.compiler.milliseconds,
            .errors = app.compiler.errors.items,
            .source = app.source.text(),
            .typing = if (nanoui.web.active) |surface| surface.ctx.focused_text != null else false,
            .frames = if (nanoui.web.active) |surface| surface.frame_count else 0,
        };
    }
};

const Control = struct { label: []const u8, value: []const u8, selected: bool, x: f32, y: f32, width: f32, height: f32 };

const State = struct {
    layers: []const Layer,
    selected: u32,
    pending: u32,
    playing: bool,
    clock: f32,
    status: []const u8,
    problem: bool,
    compiler: []const u8,
    /// How long the last compilation took; 0 before the first.
    milliseconds: u32,
    errors: []const u8,
    source: []const u8,
    /// Whether a text field has the keyboard.
    typing: bool,
    /// How many frames were drawn so far.
    frames: u32,

    const Layer = struct { title: []const u8, effect: []const u8, values: []const f32, picture: []const u8, shapes: u32 };
};

fn send(_: *App, command: App.Command) void {
    var arena: std.heap.ArenaAllocator = .init(std.heap.wasm_allocator);
    defer arena.deinit();
    rpc.HostClient(Page).callSync(arena.allocator(), .send, .{command}) catch |err| {
        std.log.err("the page did not take {t}: {t}", .{ command, err });
    };
}

pub fn main(_: std.process.Init) !void {
    // `run` never returns, so what is here lives as long as the page.
    var app: App = undefined;
    app = .init(std.heap.wasm_allocator, &app, send);
    var demo: Demo = .{ .app = &app };
    if (!ui.registerFont(@embedFile("font"))) return error.BadFont;
    try rpc.bind(&demo);
    _ = try nanoui.web.mount(.init(&app, view.view), .{ .theme = view.theme });
    nanoui.web.run();
}
