//! Packs wazigi for the page: pack-compiler <compiler.wasm> <lib dir> <out dir> <version>
//!
//! Writes compiler-<hash>.wasm.gz, library-<hash>.pack.gz, and compiler.json,
//! which names them. A pack is every file as a path length, a data length
//! (both u32, little endian), the path, and the data. The names contain
//! hashes, so that browsers can keep the files until they change.
const std = @import("std");
const Io = std.Io;

/// What wazigi reads to compile for WASI without libc.
const library = [_][]const u8{ "std", "compiler_rt", "compiler_rt.zig" };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 5) return error.WrongArguments;
    const cwd = Io.Dir.cwd();
    const compiler = try cwd.readFileAlloc(init.io, args[1], arena, .limited(1 << 28));
    var lib = try cwd.openDir(init.io, args[2], .{});
    defer lib.close(init.io);
    var out = try cwd.openDir(init.io, args[3], .{});
    defer out.close(init.io);

    const pack = try packLibrary(init.io, arena, lib);
    const manifest = .{
        .version = args[4],
        .compiler = try write(init.io, arena, out, "compiler", ".wasm", compiler),
        .library = try write(init.io, arena, out, "library", ".pack", pack),
    };
    try out.writeFile(init.io, .{ .sub_path = "compiler.json", .data = try std.json.Stringify.valueAlloc(arena, manifest, .{ .whitespace = .indent_2 }) });
}

fn packLibrary(io: Io, arena: std.mem.Allocator, lib: Io.Dir) ![]const u8 {
    var paths: std.ArrayList([]const u8) = .empty;
    for (library) |name| {
        if (std.mem.endsWith(u8, name, ".zig")) {
            try paths.append(arena, name);
            continue;
        }
        var dir = try lib.openDir(io, name, .{ .iterate = true });
        defer dir.close(io);
        var walker = try dir.walk(arena);
        while (try walker.next(io)) |entry| {
            // The rest is data for the library's own tests.
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".zig")) continue;
            const path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ name, entry.path });
            std.mem.replaceScalar(u8, path, '\\', '/');
            try paths.append(arena, path);
        }
    }
    std.mem.sort([]const u8, paths.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);

    var pack: Io.Writer.Allocating = .init(arena);
    for (paths.items) |path| {
        const data = try lib.readFileAlloc(io, path, arena, .limited(1 << 24));
        try pack.writer.writeInt(u32, @intCast(path.len), .little);
        try pack.writer.writeInt(u32, @intCast(data.len), .little);
        try pack.writer.writeAll(path);
        try pack.writer.writeAll(data);
    }
    return pack.written();
}

const Entry = struct { file: []const u8, size: usize };

fn write(io: Io, arena: std.mem.Allocator, out: Io.Dir, name: []const u8, extension: []const u8, data: []const u8) !Entry {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    const file = try std.fmt.allocPrint(arena, "{s}-{x}{s}.gz", .{ name, digest[0..6], extension });

    var compressed: Io.Writer.Allocating = try .initCapacity(arena, data.len / 2 + 64);
    const window = try arena.alloc(u8, std.compress.flate.max_window_len);
    var gzip: std.compress.flate.Compress = try .init(&compressed.writer, window, .gzip, .best);
    try gzip.writer.writeAll(data);
    try gzip.finish();
    try out.writeFile(io, .{ .sub_path = file, .data = compressed.written() });
    return .{ .file = file, .size = compressed.written().len };
}
