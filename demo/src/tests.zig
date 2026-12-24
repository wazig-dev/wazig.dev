//! Tests of the interface, without a window. With SHOTS=<directory> they also
//! save what they see as PNG files.
const std = @import("std");
const ui = @import("nanoui").ui;
const App = @import("app.zig");
const frame = @import("frame.zig");
const view = @import("view.zig");
const testing = std.testing;

test {
    _ = App;
    _ = frame;
    _ = @import("stage.zig");
}

const Fixture = struct {
    page: App.TestPage = .{},
    app: App = undefined,
    tester: ui.Tester = undefined,

    fn init(f: *Fixture, width: f32, height: f32) !void {
        if (ui.unscopedFontGeneration() == 0) try testing.expect(ui.registerFont(@embedFile("font")));
        f.app = .init(testing.allocator, &f.page, App.TestPage.send);
        try f.tester.init(testing.allocator, .init(&f.app, view.view), .{ .width = width, .height = height, .scale = 2, .theme = view.theme });
        f.app.addGallery(0);
        try f.app.loaded(1, .{ .name = "electric", .title = "Electric wazig", .summary = "", .effect = false, .size = 23454, .params = &.{
            .{ .name = "Voltage", .min = 0, .max = 1, .default = 0.4, .step = 0.01 },
            .{ .name = "Arcs", .min = 1, .max = 6, .default = 3, .step = 1 },
            .{ .name = "Branches", .min = 0, .max = 1, .default = 0.4, .step = 0.01 },
            .{ .name = "Glow", .min = 0, .max = 1, .default = 0.6, .step = 0.01 },
            .{ .name = "Speed", .min = 0, .max = 3, .default = 1, .step = 0.05 },
            .{ .name = "Hue", .min = 0, .max = 1, .default = 0.56, .step = 0.01 },
        } });
        f.page.log.clearRetainingCapacity();
        f.tester.settle(1);
    }

    fn deinit(f: *Fixture) void {
        f.tester.deinit();
        f.app.deinit();
        f.page.deinit();
    }

    /// Draws the letters as the page would: a frame made by the component.
    fn drawLetters(f: *Fixture) !void {
        const electric = @import("electric_component").Impl;
        const size = f.app.sent_layout.?[0];
        const shapes = electric.renderVector(.{
            .time_sec = 3.1,
            .delta_sec = 0,
            .width = @intFromFloat(size),
            .height = @intFromFloat(f.tester.size.h),
            .pointer_x = size * 0.72,
            .pointer_y = f.tester.size.h * 0.22,
            .pointer_down = false,
            .params = f.app.layers.items[0].visual.values,
        });
        var bytes: std.ArrayList(u8) = .empty;
        defer bytes.deinit(testing.allocator);
        for ([_]u32{ 1, 1, 0, 0, 1, 0, @intCast(shapes.len), 0 }) |word| try bytes.appendSlice(testing.allocator, &std.mem.toBytes(word));
        try bytes.appendSlice(testing.allocator, std.mem.sliceAsBytes(shapes));
        try f.app.takeFrame(bytes.items);
        f.tester.settle(0.2);
    }

    fn shot(f: *Fixture, name: []const u8) !void {
        const dir = testing.environ.getPosix("SHOTS") orelse return;
        const path = try std.fmt.allocPrint(testing.allocator, "{s}/{s}.png", .{ dir, name });
        defer testing.allocator.free(path);
        try f.tester.screenshot(path);
    }
};

test "the letters light up the stage" {
    for ([_][2]f32{ .{ 1200, 760 }, .{ 390, 700 } }, [_][]const u8{ "letters", "letters-phone" }) |size, name| {
        var f: Fixture = .{};
        try f.init(size[0], size[1]);
        defer f.deinit();
        try f.drawLetters();
        try f.shot(name);
        const pixels = try f.tester.render(testing.allocator);
        defer pixels.deinit(testing.allocator);
        var bright: usize = 0;
        for (0..pixels.width * pixels.height * 2 / 3) |i| {
            if (pixels.bytes[i * 4] > 180) bright += 1;
        }
        try testing.expect(bright > pixels.width * pixels.height / 300);
    }
}

test "a slider changes its value and asks for a new picture" {
    var f: Fixture = .{};
    try f.init(1200, 760);
    defer f.deinit();
    try f.shot("wide");
    try f.app.takeFrame(&@as([16]u8, @splat(0)));
    f.app.playing = false;
    f.app.stale = false;
    const ticks = f.page.ticks;

    const label = f.tester.findText("Voltage").?;
    f.tester.click(label.x + 200, label.y + label.h + 13);
    const values = f.app.layers.items[0].visual.values;
    try testing.expect(values[0] > 0.5);
    try testing.expectEqual(ticks + 1, f.page.ticks);
    try testing.expectApproxEqAbs(@round(values[0] * 100), values[0] * 100, 1e-3);
}

test "a gallery card can be clicked, or dragged onto the stage" {
    var f: Fixture = .{};
    try f.init(1200, 760);
    defer f.deinit();
    try f.tester.clickText("Harmonograph");
    try f.page.expectLog("load_gallery 2; ");

    const card = f.tester.findText("Plasma").?;
    f.tester.down(card.x + 5, card.y + 5);
    f.tester.move(card.x - 40, card.y);
    f.tester.move(400, 300);
    try testing.expect(f.tester.hasText("Drop it here"));
    try f.shot("dragging");
    f.tester.up();
    try f.page.expectLog("load_gallery 3; ");
    try testing.expect(!f.tester.hasText("Drop it here"));

    // Let go over the sidebar, it does nothing.
    f.tester.drag(card.x + 5, card.y + 5, card.x + 30, card.y + 90);
    try f.page.expectLog("");
}

test "the sidebar closes, and opens over the stage on a phone" {
    var f: Fixture = .{};
    try f.init(390, 700);
    defer f.deinit();
    try f.shot("phone");
    try testing.expect(!f.tester.hasText("Gallery"));
    try f.tester.clickText("Add visuals");
    try testing.expect(f.tester.hasText("Gallery"));
    try testing.expectEqual(0, f.app.sent_layout.?[0]);
    try f.shot("phone-gallery");
    try f.tester.clickText("Compile");
    try f.page.expectLog("open_source 1; ");
    f.app.sidebar = false;
    f.tester.settle(1);
    try testing.expectEqual(390, f.app.sent_layout.?[0]);
}

test "typing compiles after a pause, once the compiler is here" {
    var f: Fixture = .{};
    try f.init(1200, 760);
    defer f.deinit();
    try f.tester.clickText("Compile");
    f.app.opened(1, @embedFile("electric"));
    try f.page.expectLog("open_source 1; ");
    f.tester.settle(1);
    try f.shot("compile");
    f.tester.click(1000, 250);
    f.tester.typeText("x");
    f.tester.advance(2);
    try f.page.expectLog("");

    f.app.compiler.automatic = true;
    f.tester.typeText("y");
    f.tester.advance(App.compile_delay / 2.0);
    try f.page.expectLog("");
    f.tester.advance(App.compile_delay);
    try f.page.expectLog("compile 2; ");
    f.app.compileFailed(2, "main.zig:2:7: error: expected ';' after declaration\nconst word = \"wazig\"\n                    ^");
    f.tester.settle(1);
    try testing.expect(f.tester.containsText("expected ';'"));
    try f.shot("compile-error");
}

test "layers can be removed until none are left, and brought back" {
    var f: Fixture = .{};
    try f.init(1200, 760);
    defer f.deinit();
    f.app.addGallery(3);
    try f.app.loaded(2, App.testInfo("Kaleidoscope", true));
    f.app.addGallery(1);
    try f.app.loaded(3, App.testInfo("Harmonograph", false));
    try f.tester.clickText("Layers");
    f.tester.settle(1);
    try f.shot("layers");
    f.app.removeLayer(1);
    f.app.removeLayer(0);
    f.page.log.clearRetainingCapacity();
    f.tester.settle(1);
    try f.tester.clickText("Bring back the letters");
    try f.page.expectLog("load_gallery 4; ");
}
