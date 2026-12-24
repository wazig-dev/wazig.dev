//! What `web/component-worker.js` sends back for each frame, and the picture
//! of each layer that it becomes.
const std = @import("std");

/// `draw-shape` of `wit/visual.wit`, as it lies in memory.
pub const Shape = extern struct {
    tag: Tag,
    _: [3]u8 = @splat(0),
    x0: f32 = 0,
    y0: f32 = 0,
    x1: f32 = 0,
    y1: f32 = 0,
    x2: f32 = 0,
    y2: f32 = 0,
    radius_or_width: f32 = 0,
    r: f32 = 1,
    g: f32 = 1,
    b: f32 = 1,
    a: f32 = 1,

    pub const Tag = enum(u8) { fill_rect, stroke_rect, fill_circle, stroke_circle, line_seg, fill_triangle, _ };

    comptime {
        std.debug.assert(@sizeOf(Shape) == 48);
    }
};

pub const Picture = struct {
    shapes: std.ArrayList(Shape) = .empty,
    /// BGRA with premultiplied alpha, in rows without gaps.
    pixels: std.ArrayList(u8) = .empty,
    width: u32 = 0,
    height: u32 = 0,
    kind: Kind = .none,

    pub const Kind = enum { none, shapes, pixels };

    pub fn deinit(p: *Picture, gpa: std.mem.Allocator) void {
        p.shapes.deinit(gpa);
        p.pixels.deinit(gpa);
        p.* = .{};
    }

    pub fn set(p: *Picture, gpa: std.mem.Allocator, part: Part) !void {
        switch (part.kind) {
            .shapes => {
                try p.shapes.resize(gpa, part.width);
                @memcpy(std.mem.sliceAsBytes(p.shapes.items), part.bytes);
                p.kind = .shapes;
            },
            .pixels => {
                try p.pixels.resize(gpa, part.bytes.len);
                const from: []align(1) const [4]u8 = std.mem.bytesAsSlice([4]u8, part.bytes);
                const to = std.mem.bytesAsSlice([4]u8, p.pixels.items);
                for (from, to) |rgba, *bgra| {
                    const alpha: u32 = rgba[3];
                    for (bgra[0..3], [3]u32{ rgba[2], rgba[1], rgba[0] }) |*out, color| out.* = @intCast((color * alpha + 127) / 255);
                    bgra[3] = rgba[3];
                }
                p.width = part.width;
                p.height = part.height;
                p.kind = .pixels;
            },
        }
    }
};

pub const Part = struct {
    id: u32,
    kind: enum { shapes, pixels },
    /// The picture's size, or in `width` the number of shapes.
    width: u32,
    height: u32,
    bytes: []const u8,
};

pub const Reader = struct {
    bytes: []const u8,
    left: u32,

    const header = 16;

    pub fn init(bytes: []const u8) error{BadFrame}!Reader {
        if (bytes.len < header) return error.BadFrame;
        return .{ .bytes = bytes[header..], .left = word(bytes, 1) };
    }

    pub fn next(r: *Reader) error{BadFrame}!?Part {
        if (r.left == 0) return null;
        if (r.bytes.len < header) return error.BadFrame;
        var part: Part = .{
            .id = word(r.bytes, 0),
            .kind = switch (word(r.bytes, 1)) {
                0 => .shapes,
                1 => .pixels,
                else => return error.BadFrame,
            },
            .width = word(r.bytes, 2),
            .height = word(r.bytes, 3),
            .bytes = undefined,
        };
        const size: u64 = switch (part.kind) {
            .shapes => @as(u64, part.width) * @sizeOf(Shape),
            .pixels => std.math.mul(u64, @as(u64, part.width) * part.height, 4) catch return error.BadFrame,
        };
        if (size > r.bytes.len - header) return error.BadFrame;
        part.bytes = r.bytes[header..][0..@intCast(size)];
        r.bytes = r.bytes[header + part.bytes.len ..];
        r.left -= 1;
        return part;
    }

    fn word(bytes: []const u8, index: usize) u32 {
        return std.mem.readInt(u32, bytes[index * 4 ..][0..4], .little);
    }
};

const testing = std.testing;

fn testHeader(words: [4]u32) [16]u8 {
    var out: [16]u8 = undefined;
    for (words, 0..) |w, i| std.mem.writeInt(u32, out[i * 4 ..][0..4], w, .little);
    return out;
}

test "a frame with shapes and pixels" {
    const shape: Shape = .{ .tag = .line_seg, .x1 = 7 };
    const bytes = testHeader(.{ 1, 2, 0, 0 }) ++ testHeader(.{ 5, 0, 1, 0 }) ++ std.mem.toBytes(shape) ++
        testHeader(.{ 6, 1, 2, 1 }) ++ [_]u8{ 10, 20, 30, 255, 200, 100, 50, 128 };
    var reader: Reader = try .init(&bytes);

    var picture: Picture = .{};
    defer picture.deinit(testing.allocator);
    const first = (try reader.next()).?;
    try testing.expectEqual(5, first.id);
    try picture.set(testing.allocator, first);
    try testing.expectEqual(7, picture.shapes.items[0].x1);

    const second = (try reader.next()).?;
    try testing.expectEqual(6, second.id);
    try picture.set(testing.allocator, second);
    try testing.expectEqualSlices(u8, &.{ 30, 20, 10, 255, 25, 50, 100, 128 }, picture.pixels.items);
    try testing.expectEqual(null, try reader.next());
}

test "a frame that claims more than it holds is refused" {
    try testing.expectError(error.BadFrame, Reader.init(""));
    for ([_][16]u8{
        testHeader(.{ 1, 0, 2, 0 }),
        testHeader(.{ 1, 1, 0xffffffff, 0xffffffff }),
        testHeader(.{ 1, 9, 0, 0 }),
    }) |part| {
        const bytes = testHeader(.{ 1, 1, 0, 0 }) ++ part;
        var reader: Reader = try .init(&bytes);
        try testing.expectError(error.BadFrame, reader.next());
    }
}
