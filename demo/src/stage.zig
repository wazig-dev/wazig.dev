//! The stage: every layer's picture, one over the other.
const std = @import("std");
const ui = @import("nanoui").ui;
const App = @import("app.zig");
const frame = @import("frame.zig");

/// Draws the layers into a box of `size`.
pub fn draw(app: *App, c: *ui.Context, size: ui.Size) void {
    for (app.layers.items, 0..) |*layer, i| {
        if (layer.opacity <= 0) continue;
        const box: ui.Style = .{ .absolute = true, .width = .{ .px = size.w }, .height = .{ .px = size.h } };
        ui.keyInt(c, layer.visual.id);
        switch (layer.picture.kind) {
            .none => {},
            .shapes => {
                const canvas = ui.canvas(c, box);
                for (layer.picture.shapes.items, 0..) |shape, n| {
                    // Visuals begin by filling the stage. That would hide
                    // the layers below, so only the lowest one may.
                    if (n == 0 and i > 0 and fills(shape, size)) continue;
                    drawShape(c, canvas, shape, layer.opacity);
                }
            },
            .pixels => ui.texture(c, box, .{
                .width = layer.picture.width,
                .height = layer.picture.height,
                .bgra = layer.picture.pixels.items,
                .stride = layer.picture.width * 4,
            }, .{ 0, 0, 1, 1 }, layer.opacity),
        }
    }
}

fn fills(s: frame.Shape, size: ui.Size) bool {
    return s.tag == .fill_rect and s.x0 <= 0 and s.y0 <= 0 and s.x1 >= size.w - 1 and s.y1 >= size.h - 1;
}

fn drawShape(c: *ui.Context, canvas: *ui.Canvas, s: frame.Shape, opacity: f32) void {
    const numbers: @Vector(12, f32) = .{ s.x0, s.y0, s.x1, s.y1, s.x2, s.y2, s.radius_or_width, s.r, s.g, s.b, s.a, 0 };
    if (!std.math.isFinite(@reduce(.Add, @abs(numbers)))) return;
    const color: ui.Color = .{ .r = toSrgb(s.r), .g = toSrgb(s.g), .b = toSrgb(s.b), .a = std.math.clamp(s.a * opacity, 0, 1) };
    const size = @max(0, s.radius_or_width);
    switch (s.tag) {
        .fill_rect => canvas.rect(.{ .x = s.x0, .y = s.y0, .w = s.x1, .h = s.y1 }, color, 0),
        .stroke_rect => canvas.shapes.append(c.alloc(), .{
            .rect = .{ s.x0, s.y0, s.x1, s.y1 },
            .color = .{ 0, 0, 0, 0 },
            .border_color = .{ color.r, color.g, color.b, color.a },
            .border_width = size,
        }) catch {},
        .fill_circle => canvas.circle(.{ .x = s.x0, .y = s.y0 }, size, color),
        .stroke_circle => canvas.ring(.{ .x = s.x0, .y = s.y0 }, @max(0, s.x1), size, color),
        .line_seg => canvas.line(.{ .x = s.x0, .y = s.y0 }, .{ .x = s.x1, .y = s.y1 }, .{ .width = size, .color = color }),
        .fill_triangle => canvas.triangle(.{ .x = s.x0, .y = s.y0 }, .{ .x = s.x1, .y = s.y1 }, .{ .x = s.x2, .y = s.y2 }, color, 7),
        _ => {},
    }
}

/// Components use linear light, nanoui sRGB. A table, because this runs
/// thousands of times a frame.
fn toSrgb(linear: f32) f32 {
    const steps = 1024;
    const table = comptime blk: {
        @setEvalBranchQuota(100_000);
        var t: [steps + 1]f32 = undefined;
        for (&t, 0..) |*out, i| {
            // The square root spreads the table's steps evenly by eye.
            const root = @as(f32, @floatFromInt(i)) / steps;
            const x = root * root;
            out.* = if (x <= 0.0031308) x * 12.92 else 1.055 * std.math.pow(f32, x, 1.0 / 2.4) - 0.055;
        }
        break :blk t;
    };
    return table[@intFromFloat(@round(@sqrt(std.math.clamp(linear, 0, 1)) * steps))];
}

test toSrgb {
    try std.testing.expectApproxEqAbs(0, toSrgb(0), 1e-6);
    try std.testing.expectApproxEqAbs(1, toSrgb(1), 1e-6);
    try std.testing.expectApproxEqAbs(0.7354, toSrgb(0.5), 0.002);
    try std.testing.expectApproxEqAbs(1, toSrgb(40), 1e-6);
}
