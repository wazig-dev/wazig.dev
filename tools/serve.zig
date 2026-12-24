//! A static file server for local use, answering as GitHub Pages does:
//! serve <dir> [--port 8000] [--base /pr1/]
const std = @import("std");
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.MissingDirectory;
    var port: u16 = 8000;
    var base: []const u8 = "/";
    var i: usize = 2;
    while (i + 1 < args.len) : (i += 2) {
        if (std.mem.eql(u8, args[i], "--port")) {
            port = try std.fmt.parseInt(u16, args[i + 1], 10);
        } else if (std.mem.eql(u8, args[i], "--base")) {
            base = args[i + 1];
        } else return error.UnknownOption;
    }
    if (base.len == 0 or base[0] != '/' or base[base.len - 1] != '/') return error.BaseNeedsSlashes;

    var dir = try Io.Dir.cwd().openDir(io, args[1], .{});
    defer dir.close(io);
    const address: Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    var server = try address.listen(io, .{ .reuse_address = true });
    defer server.deinit(io);
    std.debug.print("Serving {s} at http://127.0.0.1:{d}{s}\n", .{ args[1], port, base });

    var group: Io.Group = .init;
    defer group.cancel(io);
    while (true) {
        const stream = server.accept(io) catch |err| switch (err) {
            error.ConnectionAborted => continue,
            else => return err,
        };
        group.concurrent(io, serve, .{ io, init.gpa, dir, base, stream }) catch serve(io, init.gpa, dir, base, stream);
    }
}

fn serve(io: Io, gpa: std.mem.Allocator, dir: Io.Dir, base: []const u8, stream: Io.net.Stream) void {
    defer stream.close(io);
    var in_buffer: [16 * 1024]u8 = undefined;
    var out_buffer: [16 * 1024]u8 = undefined;
    var in = stream.reader(io, &in_buffer);
    var out = stream.writer(io, &out_buffer);
    var http: std.http.Server = .init(&in.interface, &out.interface);
    while (http.reader.state == .ready) {
        var request = http.receiveHead() catch return;
        respond(io, gpa, dir, base, &request) catch return;
    }
}

fn respond(io: Io, gpa: std.mem.Allocator, dir: Io.Dir, base: []const u8, request: *std.http.Server.Request) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var status: std.http.Status = .ok;
    const found = blk: {
        const path = filePath(arena, base, request.head.target) catch break :blk null;
        const body = dir.readFileAlloc(io, path, arena, .limited(1 << 30)) catch break :blk null;
        break :blk .{ path, body };
    };
    const path, const body = found orelse missing: {
        status = .not_found;
        break :missing .{ "404.html", dir.readFileAlloc(io, "404.html", arena, .limited(1 << 20)) catch "Not found" };
    };
    try request.respond(body, .{ .status = status, .extra_headers = &.{
        .{ .name = "content-type", .value = contentType(path) },
        .{ .name = "cache-control", .value = "no-store" },
        .{ .name = "access-control-allow-origin", .value = "*" },
    } });
}

/// The file a request asks for, below the served directory.
fn filePath(arena: std.mem.Allocator, base: []const u8, target: []const u8) ![]const u8 {
    const end = std.mem.indexOfAny(u8, target, "?#") orelse target.len;
    const decoded = std.Uri.percentDecodeInPlace(try arena.dupe(u8, target[0..end]));
    if (!std.mem.startsWith(u8, decoded, base)) return error.OutsideBase;
    const relative = decoded[base.len..];
    var parts = std.mem.splitAny(u8, relative, "/\\");
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return error.OutsideBase;
    if (relative.len == 0 or relative[relative.len - 1] == '/') return std.mem.concat(arena, u8, &.{ relative, "index.html" });
    return relative;
}

fn contentType(path: []const u8) []const u8 {
    const types = .{
        .{ ".html", "text/html; charset=utf-8" },
        .{ ".css", "text/css; charset=utf-8" },
        .{ ".js", "text/javascript; charset=utf-8" },
        .{ ".json", "application/json" },
        .{ ".svg", "image/svg+xml" },
        .{ ".wasm", "application/wasm" },
        .{ ".gz", "application/gzip" },
        .{ ".txt", "text/plain; charset=utf-8" },
        .{ ".zig", "text/plain; charset=utf-8" },
        .{ ".wit", "text/plain; charset=utf-8" },
    };
    inline for (types) |t| if (std.mem.endsWith(u8, path, t[0])) return t[1];
    return "application/octet-stream";
}

test filePath {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try std.testing.expectEqualStrings("index.html", try filePath(arena, "/", "/"));
    try std.testing.expectEqualStrings("web/main.js", try filePath(arena, "/pr1/", "/pr1/web/main.js?x=1"));
    try std.testing.expectEqualStrings("a b.txt", try filePath(arena, "/", "/a%20b.txt"));
    try std.testing.expectError(error.OutsideBase, filePath(arena, "/pr1/", "/web/main.js"));
    try std.testing.expectError(error.OutsideBase, filePath(arena, "/", "/a/%2e%2e/%2E%2E/secret"));
    try std.testing.expectError(error.OutsideBase, filePath(arena, "/", "/..%5csecret"));
}
