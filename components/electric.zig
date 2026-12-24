//! Spells a word in electric arcs. Try another: any lowercase letters work.
const word = "wazig";

const std = @import("std");
const sdk = @import("sdk");

const params = [_]sdk.ParamSpec{
    .{ .name = "Voltage", .min_val = 0, .max_val = 1, .default_val = 0.4, .step = 0.01 },
    .{ .name = "Arcs", .min_val = 1, .max_val = 6, .default_val = 3, .step = 1 },
    .{ .name = "Branches", .min_val = 0, .max_val = 1, .default_val = 0.4, .step = 0.01 },
    .{ .name = "Glow", .min_val = 0, .max_val = 1, .default_val = 0.6, .step = 0.01 },
    .{ .name = "Speed", .min_val = 0, .max_val = 3, .default_val = 1, .step = 0.05 },
    .{ .name = "Hue", .min_val = 0, .max_val = 1, .default_val = 0.56, .step = 0.01 },
};

pub const Impl = struct {
    pub fn describe() sdk.ComponentInfo {
        return .{
            .id = "electric",
            .title = "Electric wazig",
            .summary = "Arcs that jump along the letters and reach for the pointer.",
            .role = .generator,
            .preferred_output = .vector_scene,
            .params = &params,
        };
    }

    pub fn renderVector(ctx: sdk.FrameContext) []const sdk.Shape {
        const settings: Settings = .from(ctx);
        var canvas: Canvas = .{ .shapes = sdk.allocSlice(sdk.Shape, max_shapes), .settings = settings };
        canvas.add(.fillRect(0, 0, settings.size[0], settings.size[1], .{ 0.0014, 0.0024, 0.0060, 1 }));
        strike(settings, &canvas);
        return canvas.shapes[0..canvas.len];
    }

    pub fn renderPixels(ctx: sdk.FrameContext) sdk.PixelFrame {
        const width = 320;
        const height: u32 = @intFromFloat(std.math.clamp(@round(320 * @as(f32, @floatFromInt(ctx.height)) / @as(f32, @floatFromInt(@max(ctx.width, 1)))), 64, 640));
        var small = ctx;
        small.width = width;
        small.height = height;
        const shrink = @as(f32, width) / @as(f32, @floatFromInt(@max(ctx.width, 1)));
        small.pointer_x *= shrink;
        small.pointer_y *= shrink;
        const settings: Settings = .from(small);

        var light: Light = .{ .width = width, .height = height, .energy = sdk.allocSlice(f32, width * height), .radius = 3 + 7 * settings.glow };
        @memset(light.energy, 0);
        strike(settings, &light);

        const color = sdk.hsvSrgb8(settings.hue, 0.85, 1);
        const rgba = sdk.allocSlice(u8, width * height * 4);
        for (light.energy, 0..) |energy, i| {
            const halo = energy / (0.6 + energy);
            const core = @max(0, (energy - 1.1) / (0.9 + energy));
            for (0..3) |k| {
                const base: f32 = @floatFromInt(color[k]);
                rgba[i * 4 + k] = @intFromFloat(@min(255, 4 + base * halo * 0.9 + (255 - base) * core));
            }
            rgba[i * 4 + 3] = 255;
        }
        return .{ .width = width, .height = height, .rgba = rgba };
    }
};

const Vec = @Vector(2, f32);

const Settings = struct {
    voltage: f32,
    arcs: u32,
    branches: f32,
    glow: f32,
    time: f32,
    hue: f32,
    size: Vec,
    pointer: ?Vec,
    pressed: bool,

    fn from(ctx: sdk.FrameContext) Settings {
        const size: Vec = .{ @floatFromInt(@max(ctx.width, 1)), @floatFromInt(@max(ctx.height, 1)) };
        const p: Vec = .{ ctx.pointer_x, ctx.pointer_y };
        const inside = p[0] > 0 and p[1] > 0 and p[0] < size[0] and p[1] < size[1];
        return .{
            .voltage = std.math.clamp(ctx.param(0, 0.4), 0, 1),
            .arcs = @intFromFloat(std.math.clamp(ctx.param(1, 3), 1, 6)),
            .branches = std.math.clamp(ctx.param(2, 0.4), 0, 1),
            .glow = std.math.clamp(ctx.param(3, 0.6), 0, 1),
            // Wrapped, so that a page left open for days still has precise time.
            .time = @mod(ctx.time_sec * std.math.clamp(ctx.param(4, 1), 0, 3), 4096),
            .hue = ctx.param(5, 0.56),
            .size = size,
            .pointer = if (inside) p else null,
            .pressed = ctx.pointer_down,
        };
    }
};

// Letters: strokes in a box where 0 is the top of an x and 1 is the baseline.

const Stroke = union(enum) {
    line: []const [2]f32,
    /// Center x and y, radius x and y, then degrees from and to. 0 is right,
    /// 90 is down.
    arc: [6]f32,
};

const Glyph = struct { width: f32, strokes: []const Stroke };

const bowl: Stroke = .{ .arc = .{ 0.45, 0.5, 0.45, 0.5, 0, 360 } };

fn glyph(letter: u8) Glyph {
    return switch (letter) {
        'a' => .{ .width = 0.9, .strokes = &.{ bowl, .{ .line = &.{ .{ 0.9, 0 }, .{ 0.9, 1 } } } } },
        'b' => .{ .width = 0.9, .strokes = &.{ .{ .line = &.{ .{ 0, -0.5 }, .{ 0, 1 } } }, bowl } },
        'c' => .{ .width = 0.8, .strokes = &.{.{ .arc = .{ 0.45, 0.5, 0.45, 0.5, -45, -315 } }} },
        'd' => .{ .width = 0.9, .strokes = &.{ bowl, .{ .line = &.{ .{ 0.9, -0.5 }, .{ 0.9, 1 } } } } },
        'e' => .{ .width = 0.9, .strokes = &.{ .{ .line = &.{ .{ 0.02, 0.5 }, .{ 0.9, 0.5 } } }, .{ .arc = .{ 0.45, 0.5, 0.45, 0.5, 0, -315 } } } },
        'f' => .{ .width = 0.6, .strokes = &.{ .{ .arc = .{ 0.5, -0.2, 0.25, 0.3, -70, -180 } }, .{ .line = &.{ .{ 0.25, -0.2 }, .{ 0.25, 1 } } }, .{ .line = &.{ .{ 0, 0 }, .{ 0.58, 0 } } } } },
        'g' => .{ .width = 0.9, .strokes = &.{ bowl, .{ .line = &.{ .{ 0.9, 0 }, .{ 0.9, 1.1 } } }, .{ .arc = .{ 0.45, 1.1, 0.45, 0.4, 0, 150 } } } },
        'h' => .{ .width = 0.8, .strokes = &.{ .{ .line = &.{ .{ 0, -0.5 }, .{ 0, 1 } } }, .{ .arc = .{ 0.4, 0.4, 0.4, 0.4, -180, 0 } }, .{ .line = &.{ .{ 0.8, 0.4 }, .{ 0.8, 1 } } } } },
        'i' => .{ .width = 0.12, .strokes = &.{ .{ .line = &.{ .{ 0.06, 0 }, .{ 0.06, 1 } } }, .{ .arc = .{ 0.06, -0.36, 0.06, 0.06, 0, 360 } } } },
        'j' => .{ .width = 0.36, .strokes = &.{ .{ .line = &.{ .{ 0.3, 0 }, .{ 0.3, 1.1 } } }, .{ .arc = .{ 0.05, 1.1, 0.25, 0.4, 0, 110 } }, .{ .arc = .{ 0.3, -0.36, 0.06, 0.06, 0, 360 } } } },
        'k' => .{ .width = 0.75, .strokes = &.{ .{ .line = &.{ .{ 0, -0.5 }, .{ 0, 1 } } }, .{ .line = &.{ .{ 0.7, 0 }, .{ 0, 0.6 } } }, .{ .line = &.{ .{ 0.25, 0.4 }, .{ 0.75, 1 } } } } },
        'l' => .{ .width = 0.12, .strokes = &.{.{ .line = &.{ .{ 0.06, -0.5 }, .{ 0.06, 1 } } }} },
        'm' => .{ .width = 1.2, .strokes = &.{ .{ .line = &.{ .{ 0, 0 }, .{ 0, 1 } } }, .{ .arc = .{ 0.3, 0.35, 0.3, 0.35, -180, 0 } }, .{ .line = &.{ .{ 0.6, 0.35 }, .{ 0.6, 1 } } }, .{ .arc = .{ 0.9, 0.35, 0.3, 0.35, -180, 0 } }, .{ .line = &.{ .{ 1.2, 0.35 }, .{ 1.2, 1 } } } } },
        'n' => .{ .width = 0.8, .strokes = &.{ .{ .line = &.{ .{ 0, 0 }, .{ 0, 1 } } }, .{ .arc = .{ 0.4, 0.4, 0.4, 0.4, -180, 0 } }, .{ .line = &.{ .{ 0.8, 0.4 }, .{ 0.8, 1 } } } } },
        'o' => .{ .width = 0.9, .strokes = &.{bowl} },
        'p' => .{ .width = 0.9, .strokes = &.{ .{ .line = &.{ .{ 0, 0 }, .{ 0, 1.5 } } }, bowl } },
        'q' => .{ .width = 0.9, .strokes = &.{ bowl, .{ .line = &.{ .{ 0.9, 0 }, .{ 0.9, 1.5 } } } } },
        'r' => .{ .width = 0.6, .strokes = &.{ .{ .line = &.{ .{ 0, 0 }, .{ 0, 1 } } }, .{ .arc = .{ 0.4, 0.45, 0.4, 0.45, -180, -60 } } } },
        's' => .{ .width = 0.75, .strokes = &.{ .{ .arc = .{ 0.38, 0.25, 0.35, 0.25, -30, -270 } }, .{ .arc = .{ 0.38, 0.75, 0.35, 0.25, -90, 150 } } } },
        't' => .{ .width = 0.6, .strokes = &.{ .{ .line = &.{ .{ 0.3, -0.4 }, .{ 0.3, 0.8 } } }, .{ .arc = .{ 0.5, 0.8, 0.2, 0.2, 180, 60 } }, .{ .line = &.{ .{ 0, 0 }, .{ 0.6, 0 } } } } },
        'u' => .{ .width = 0.8, .strokes = &.{ .{ .line = &.{ .{ 0, 0 }, .{ 0, 0.6 } } }, .{ .arc = .{ 0.4, 0.6, 0.4, 0.4, 180, 0 } }, .{ .line = &.{ .{ 0.8, 0 }, .{ 0.8, 1 } } } } },
        'v' => .{ .width = 0.8, .strokes = &.{.{ .line = &.{ .{ 0, 0 }, .{ 0.4, 1 }, .{ 0.8, 0 } } }} },
        'w' => .{ .width = 1.1, .strokes = &.{.{ .line = &.{ .{ 0, 0 }, .{ 0.28, 1 }, .{ 0.55, 0.2 }, .{ 0.82, 1 }, .{ 1.1, 0 } } }} },
        'x' => .{ .width = 0.75, .strokes = &.{ .{ .line = &.{ .{ 0, 0 }, .{ 0.75, 1 } } }, .{ .line = &.{ .{ 0.75, 0 }, .{ 0, 1 } } } } },
        'y' => .{ .width = 0.8, .strokes = &.{ .{ .line = &.{ .{ 0, 0 }, .{ 0.42, 1 } } }, .{ .line = &.{ .{ 0.8, 0 }, .{ 0.22, 1.5 } } } } },
        'z' => .{ .width = 0.8, .strokes = &.{.{ .line = &.{ .{ 0, 0 }, .{ 0.8, 0 }, .{ 0, 1 }, .{ 0.8, 1 } } }} },
        else => .{ .width = 0.4, .strokes = &.{} },
    };
}

const letter_gap = 0.34;
const top = -0.5;
const bottom = 1.5;

const word_width = blk: {
    var w: f32 = 0;
    for (word) |c| w += glyph(c).width + letter_gap;
    break :blk @max(w - letter_gap, 1);
};

/// Where the word goes: centered, and as large as fits.
const Placement = struct {
    origin: Vec,
    scale: f32,

    fn of(size: Vec) Placement {
        const scale = @min(size[0] * 0.84 / word_width, size[1] * 0.66 / (bottom - top), 260);
        return .{
            .scale = scale,
            .origin = .{ (size[0] - word_width * scale) / 2, (size[1] - (bottom + top) * scale) / 2 },
        };
    }

    fn at(p: Placement, point: Vec) Vec {
        return p.origin + point * @as(Vec, @splat(p.scale));
    }
};

/// A stroke as evenly spaced points.
const Path = struct {
    points: [128]Vec = undefined,
    len: usize = 0,
    /// The distance between two points, where the glyph is 1 high.
    const spacing = 0.055;

    fn of(stroke: Stroke, offset: f32) Path {
        var path: Path = .{};
        const shift: Vec = .{ offset, 0 };
        switch (stroke) {
            .line => |corners| for (corners[0 .. corners.len - 1], corners[1..]) |a, b| {
                const from: Vec = a;
                const to: Vec = b;
                const n: usize = @intFromFloat(@max(1, @round(length(to - from) / spacing)));
                for (0..n) |i| path.add(shift + mix(from, to, ratio(i, n)));
                path.add(shift + to);
            },
            .arc => |v| {
                const sweep = (v[5] - v[4]) * std.math.pi / 180;
                const n: usize = @intFromFloat(@max(10, @round(@abs(sweep) * (v[2] + v[3]) / 2 / spacing)));
                for (0..n + 1) |i| {
                    const angle = v[4] * std.math.pi / 180 + sweep * ratio(i, n);
                    path.add(shift + Vec{ v[0] + v[2] * @cos(angle), v[1] + v[3] * @sin(angle) });
                }
            },
        }
        return path;
    }

    fn add(path: *Path, point: Vec) void {
        if (path.len == path.points.len) return;
        path.points[path.len] = point;
        path.len += 1;
    }
};

const Kind = enum {
    /// A bolt that follows a letter.
    arc,
    /// A thin bolt that leaves one.
    branch,
};

/// Draws one moment of the discharge into `out`, which has two methods:
/// `segment(from, to, kind, energy)`, and `glow(place, points)` for the steady
/// light around a letter.
fn strike(s: Settings, out: anytype) void {
    const place: Placement = .of(s.size);
    var nearest: [3]Near = @splat(.{});
    var x: f32 = 0;
    for (word, 0..) |letter, letter_index| {
        const g = glyph(letter);
        for (g.strokes, 0..) |stroke, stroke_index| {
            const path: Path = .of(stroke, x);
            const id: u32 = @intCast(letter_index * 16 + stroke_index);
            const points = path.points[0..path.len];
            out.glow(place, points);
            for (0..s.arcs) |arc| bolt(s, place, points, id * 8 + @as(u32, @intCast(arc)), arc, out);
            branches(s, place, points, id, out);
            if (s.pointer) |pointer| for (points, 0..) |p, i| {
                if (i % 5 == 2) Near.keep(&nearest, .{ .from = place.at(p), .distance = length(place.at(p) - pointer), .letter = letter_index });
            };
        }
        x += g.width + letter_gap;
    }

    const pointer = s.pointer orelse return;
    const reach = place.scale * @as(f32, if (s.pressed) 2.6 else 1.1) * (0.5 + s.voltage);
    for (nearest, 0..) |near, i| {
        if (near.distance > reach) continue;
        const e: Epoch = .at(s.time, 14, 900 + @as(u32, @intCast(i)));
        leap(near.from, pointer, e.seed, place.scale * 0.09, 0.9 * e.fade() * (1 - near.distance / reach) + 0.15, out);
    }
}

/// The closest point of each of the closest letters.
const Near = struct {
    from: Vec = .{ 0, 0 },
    distance: f32 = std.math.inf(f32),
    letter: usize = std.math.maxInt(usize),

    fn keep(list: []Near, new: Near) void {
        for (list) |*n| if (n.letter == new.letter) {
            if (new.distance < n.distance) n.* = new;
            return;
        };
        var worst = &list[0];
        for (list[1..]) |*n| if (n.distance > worst.distance) {
            worst = n;
        };
        if (new.distance < worst.distance) worst.* = new;
    }
};

/// A bolt keeps its shape for a moment, then strikes again somewhere else.
/// Each has its own rhythm, so that the picture as a whole never flashes.
const Epoch = struct {
    seed: u32,
    age: f32,

    fn at(time: f32, rate: f32, id: u32) Epoch {
        const own = time * rate * (0.75 + 0.5 * unit(id, 1)) + 64 * unit(id, 2);
        return .{ .seed = hash(id, @intFromFloat(@floor(own))), .age = own - @floor(own) };
    }

    fn fade(e: Epoch) f32 {
        return 1 - 0.45 * e.age;
    }
};

fn bolt(s: Settings, place: Placement, points: []const Vec, id: u32, order: usize, out: anytype) void {
    const e: Epoch = .at(s.time, if (order == 0) 9 else 13, id);
    const rank: f32 = @floatFromInt(order);
    // Small strokes, such as the dot of an i, stay closer to their shape.
    const small = @min(1, @as(f32, @floatFromInt(points.len)) / 22);
    const reach = (0.012 + 0.085 * s.voltage) * (1 + 0.55 * rank) * small;
    // The first bolt has every point, which keeps the letter easy to read.
    const step: usize = if (order == 0) 1 else 2;
    const last = points.len - 1;
    var previous = place.at(points[0]);
    var i: usize = 0;
    while (i < last) {
        i = @min(i + step, last);
        const along: f32 = @floatFromInt(i);
        const loose = @min(1, @as(f32, @floatFromInt(@min(i, last - i))) / 3);
        const wave = jagged(along * 0.21, e.seed) + 0.55 * jagged(along * 0.52, e.seed +% 1) + 0.35 * jagged(along * 1.1, e.seed +% 2);
        const drift = 0.35 * @sin(along * 0.35 + s.time * 5 + rank * 2);
        const away: Vec = @splat((wave + drift) * reach * loose);
        const next = place.at(points[i] + normal(points, i) * away);
        out.segment(previous, next, .arc, e.fade() * (1 - 0.13 * rank));
        previous = next;
    }
}

fn branches(s: Settings, place: Placement, points: []const Vec, id: u32, out: anytype) void {
    const slots = points.len / 9;
    for (0..slots) |slot| {
        const e: Epoch = .at(s.time, 8, 5000 + id * 32 + @as(u32, @intCast(slot)));
        if (unit(e.seed, 3) > s.branches * 0.55) continue;
        const start: usize = @min(@as(usize, @intFromFloat(unit(e.seed, 4) * @as(f32, @floatFromInt(points.len)))), points.len - 1);
        const side: f32 = if (unit(e.seed, 5) < 0.5) -1 else 1;
        const n = normal(points, start) * @as(Vec, @splat(side));
        const lean = (unit(e.seed, 6) - 0.5) * 1.6;
        const direction = n + Vec{ -n[1], n[0] } * @as(Vec, @splat(lean));
        const far = 0.14 + 0.34 * unit(e.seed, 7) * (0.4 + s.voltage);
        leap(place.at(points[start]), place.at(points[start] + direction * @as(Vec, @splat(far))), e.seed, place.scale * 0.05, 0.75 * e.fade(), out);
    }
}

/// A jagged bolt from one point to another, thinner toward its end.
fn leap(from: Vec, to: Vec, seed: u32, spread: f32, energy: f32, out: anytype) void {
    const n = 9;
    const along = to - from;
    const size = @max(length(along), 0.001);
    const across: Vec = .{ -along[1] / size, along[0] / size };
    var previous = from;
    for (1..n + 1) |i| {
        const t = ratio(i, n);
        const away: Vec = @splat((unit(seed, 20 + @as(u32, @intCast(i))) * 2 - 1) * spread * @sin(t * std.math.pi) * 1.4);
        const next = mix(from, to, t) + across * away;
        out.segment(previous, next, .branch, energy * (1 - 0.6 * t));
        previous = next;
    }
}

// Two places to draw: a list of shapes, or a small image.

const max_shapes = 7000;

const Canvas = struct {
    shapes: []sdk.Shape,
    len: usize = 0,
    settings: Settings,

    fn add(c: *Canvas, shape: sdk.Shape) void {
        if (c.len == c.shapes.len) return;
        c.shapes[c.len] = shape;
        c.len += 1;
    }

    fn line(c: *Canvas, a: Vec, b: Vec, width: f32, color: [4]f32) void {
        c.add(.line(a[0], a[1], b[0], b[1], width, color));
    }

    /// Wide lines over one another. The wider they are, the longer their
    /// pieces: it looks the same, and is much less to draw.
    fn glow(c: *Canvas, place: Placement, points: []const Vec) void {
        const s = c.settings;
        const Layer = struct { width: f32, opacity: f32, step: usize };
        for ([_]Layer{
            .{ .width = 0.80, .opacity = 0.06, .step = 7 },
            .{ .width = 0.56, .opacity = 0.08, .step = 5 },
            .{ .width = 0.36, .opacity = 0.12, .step = 3 },
            .{ .width = 0.18, .opacity = 0.22, .step = 2 },
        }) |layer| {
            const width = layer.width * place.scale * (0.35 + 0.65 * s.glow);
            var i: usize = 0;
            while (i + 1 < points.len) : (i += layer.step) {
                const a = place.at(points[i]);
                const b = place.at(points[@min(i + layer.step, points.len - 1)]);
                c.line(a, b, width, sdk.hsvLinear(s.hue, 0.9, 1, overlap(layer.opacity * s.glow, width, length(b - a))));
            }
        }
    }

    fn segment(c: *Canvas, a: Vec, b: Vec, kind: Kind, energy: f32) void {
        const s = c.settings;
        const scale = Placement.of(s.size).scale;
        const piece = length(b - a);
        switch (kind) {
            .arc => {
                const width = 0.05 * scale;
                c.line(a, b, width, sdk.hsvLinear(s.hue + 0.02, 0.75, 1, overlap(0.34 * energy, width, piece)));
                c.line(a, b, 0.008 * scale + 0.7, core(s.hue, 0.1, energy));
            },
            .branch => {
                const width = 0.032 * scale;
                c.line(a, b, width, sdk.hsvLinear(s.hue + 0.05, 0.8, 1, overlap(0.25 * energy, width, piece)));
                c.line(a, b, 0.005 * scale + 0.5, core(s.hue + 0.03, 0.25, energy));
            },
        }
    }

    /// A bolt's bright middle. It dims toward the glow's color and stays
    /// opaque: see-through lines would show a bead wherever two meet.
    fn core(hue: f32, saturation: f32, energy: f32) [4]f32 {
        return sdk.hsvLinear(hue, saturation + 0.8 * (1 - energy), 0.55 + 0.45 * energy, 1);
    }

    /// The opacity for one of many wide, overlapping lines so that together
    /// they come to `opacity`.
    fn overlap(opacity: f32, width: f32, piece: f32) f32 {
        const layers = 1 + width / @max(piece, 0.5);
        return 1 - std.math.pow(f32, 1 - std.math.clamp(opacity, 0, 0.99), 1 / layers);
    }
};

const Light = struct {
    width: u32,
    height: u32,
    energy: []f32,
    radius: f32,

    fn glow(l: *Light, place: Placement, points: []const Vec) void {
        for (points[0 .. points.len - 1], points[1..]) |a, b| l.add(place.at(a), place.at(b), 0.05);
    }

    fn segment(l: *Light, a: Vec, b: Vec, kind: Kind, energy: f32) void {
        l.add(a, b, energy * @as(f32, switch (kind) {
            .arc => 0.16,
            .branch => 0.08,
        }));
    }

    fn add(l: *Light, a: Vec, b: Vec, strength: f32) void {
        const low = @max(@min(a, b) - @as(Vec, @splat(l.radius)), @as(Vec, @splat(0)));
        const limit: Vec = .{ @floatFromInt(l.width), @floatFromInt(l.height) };
        const high = @min(@max(a, b) + @as(Vec, @splat(l.radius)), limit);
        if (low[0] >= high[0] or low[1] >= high[1]) return;
        const along = b - a;
        const size = @max(@reduce(.Add, along * along), 0.0001);
        for (@as(usize, @intFromFloat(low[1]))..@as(usize, @intFromFloat(high[1]))) |y| {
            for (@as(usize, @intFromFloat(low[0]))..@as(usize, @intFromFloat(high[0]))) |x| {
                const p: Vec = .{ @as(f32, @floatFromInt(x)) + 0.5, @as(f32, @floatFromInt(y)) + 0.5 };
                const t = std.math.clamp(@reduce(.Add, (p - a) * along) / size, 0, 1);
                const off = p - a - along * @as(Vec, @splat(t));
                const near = 1 - @reduce(.Add, off * off) / (l.radius * l.radius);
                if (near > 0) l.energy[y * l.width + x] += strength * near * near * near;
            }
        }
    }
};

// Small helpers.

fn length(v: Vec) f32 {
    return @sqrt(@reduce(.Add, v * v));
}

fn mix(a: Vec, b: Vec, t: f32) Vec {
    return a + (b - a) * @as(Vec, @splat(t));
}

fn ratio(i: usize, n: usize) f32 {
    return @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
}

fn normal(points: []const Vec, i: usize) Vec {
    const d = points[@min(i + 1, points.len - 1)] - points[i -| 1];
    const size = @max(length(d), 0.0001);
    return .{ -d[1] / size, d[0] / size };
}

fn hash(a: u32, b: i32) u32 {
    var h = a *% 0x9e3779b1 ^ @as(u32, @bitCast(b)) *% 0x85ebca77;
    h = (h ^ (h >> 15)) *% 0x2c1b3c6d;
    h = (h ^ (h >> 12)) *% 0x297a2d39;
    return h ^ (h >> 15);
}

/// A number from 0 to 1 that is always the same for the same arguments.
fn unit(seed: u32, i: u32) f32 {
    return @as(f32, @floatFromInt(hash(seed, @bitCast(i)) >> 8)) / (1 << 24);
}

/// A zigzag through random heights from -1 to 1.
fn jagged(x: f32, seed: u32) f32 {
    const cell: u32 = @intFromFloat(@floor(x));
    const a = unit(seed, cell + 100) * 2 - 1;
    const b = unit(seed, cell + 101) * 2 - 1;
    return a + (b - a) * (x - @floor(x));
}

pub const panic = sdk.panic;
pub const cabi_realloc = sdk.cabiReallocExport;

comptime {
    sdk.exportSource(Impl);
}

fn testContext(width: u32, height: u32, values: []const f32) sdk.FrameContext {
    return .{ .time_sec = 12.5, .delta_sec = 0.016, .width = width, .height = height, .pointer_x = 300, .pointer_y = 200, .pointer_down = true, .params = values };
}

test "the word stays on the stage at any size" {
    for ([_][2]u32{ .{ 1200, 700 }, .{ 360, 420 }, .{ 2400, 300 }, .{ 1, 1 } }) |size| {
        const w: f32 = @floatFromInt(size[0]);
        const h: f32 = @floatFromInt(size[1]);
        const place: Placement = .of(.{ w, h });
        const a = place.at(.{ 0, top });
        const b = place.at(.{ word_width, bottom });
        try std.testing.expect(a[0] >= 0 and a[1] >= 0 and b[0] <= w and b[1] <= h);
    }
}

test "every letter has strokes that fit its box" {
    for ('a'..'z' + 1) |c| {
        const g = glyph(@intCast(c));
        try std.testing.expect(g.strokes.len > 0);
        for (g.strokes) |stroke| {
            const path: Path = .of(stroke, 0);
            try std.testing.expect(path.len >= 2 and path.len < path.points.len);
            for (path.points[0..path.len]) |p| {
                try std.testing.expect(p[0] >= -0.13 and p[0] <= g.width + 0.02);
                try std.testing.expect(p[1] >= top - 0.01 and p[1] <= bottom + 0.01);
            }
        }
    }
}

test "the most demanding settings fit the shape limit, with finite numbers" {
    for ([_][]const f32{ &.{ 1, 6, 1, 1, 3, 1 }, &.{ 0, 1, 0, 0, 0, 0 }, &.{} }) |values| {
        const shapes = Impl.renderVector(testContext(1200, 700, values));
        try std.testing.expect(shapes.len > 300 and shapes.len < max_shapes);
        for (shapes) |s| {
            for ([_]f32{ s.x0, s.y0, s.x1, s.y1, s.radius_or_width, s.r, s.g, s.b }) |v| try std.testing.expect(std.math.isFinite(v));
            try std.testing.expect(s.a >= 0 and s.a <= 1);
        }
    }
}

test "the same moment always looks the same" {
    const a = Impl.renderVector(testContext(800, 500, &.{}));
    const b = Impl.renderVector(testContext(800, 500, &.{}));
    try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a), std.mem.sliceAsBytes(b));
}

test "pixels light up along the letters" {
    const frame = Impl.renderPixels(testContext(1200, 700, &.{}));
    var lit: usize = 0;
    for (0..frame.width * frame.height) |i| {
        if (frame.rgba[i * 4 + 2] > 100) lit += 1;
    }
    try std.testing.expect(lit > frame.width * frame.height / 50 and lit < frame.width * frame.height / 2);
}
