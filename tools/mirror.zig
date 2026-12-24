//! Downloads the components of components/registry.zon for the site:
//! mirror <registry.zon> <out dir>
//!
//! Writes each one as <sha256>.wasm, and index.json, which web/oci.js reads.
const std = @import("std");
const Io = std.Io;

const Component = struct {
    /// Registry and repository.
    name: []const u8,
    tag: []const u8,
    /// The manifest's.
    digest: []const u8,
};

const Manifest = struct {
    layers: []const Layer = &.{},

    const Layer = struct { mediaType: []const u8, digest: []const u8, size: u64 };
};

const Copy = struct { name: []const u8, tag: []const u8, digest: []const u8, layer: []const u8, file: []const u8 };

const manifest_type = "application/vnd.oci.image.manifest.v1+json";
const max_bytes = 16 << 20;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3) return error.WrongArguments;
    const source = try Io.Dir.cwd().readFileAllocOptions(init.io, args[1], arena, .limited(1 << 20), .of(u8), 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const components = std.zon.parse.fromSlice([]const Component, .{ .gpa = init.gpa, .arena = arena, .source = source, .diagnostics = &diagnostics }) catch |err| {
        diagnostics.log(args[1]);
        return err;
    };
    var out = try Io.Dir.cwd().createDirPathOpen(init.io, args[2], .{});
    defer out.close(init.io);

    var client: std.http.Client = .{ .allocator = init.gpa, .io = init.io };
    defer client.deinit();
    const copies = try arena.alloc(Copy, components.len);
    for (components, copies) |component, *copy| {
        copy.* = fetchComponent(init.io, arena, &client, component, out) catch |err| {
            std.log.err("{s}:{s}: {t}", .{ component.name, component.tag, err });
            return err;
        };
        std.log.info("{s}:{s} is {s}", .{ copy.name, copy.tag, copy.file });
    }
    const index = try std.json.Stringify.valueAlloc(arena, .{ .components = copies }, .{ .whitespace = .indent_2 });
    try out.writeFile(init.io, .{ .sub_path = "index.json", .data = index });
}

fn fetchComponent(io: Io, arena: std.mem.Allocator, client: *std.http.Client, component: Component, out: Io.Dir) !Copy {
    const registry, const repository = std.mem.cutScalar(u8, component.name, '/') orelse return error.BadName;
    const token = try getToken(arena, client, registry, repository);

    const manifest_bytes = try get(arena, client, try std.fmt.allocPrint(arena, "https://{s}/v2/{s}/manifests/{s}", .{ registry, repository, component.digest }), token);
    try verify(manifest_bytes, component.digest);
    const layer = try wasmLayer(arena, manifest_bytes);
    const wasm = try get(arena, client, try std.fmt.allocPrint(arena, "https://{s}/v2/{s}/blobs/{s}", .{ registry, repository, layer.digest }), token);
    try verify(wasm, layer.digest);

    const file = try std.fmt.allocPrint(arena, "{s}.wasm", .{layer.digest["sha256:".len..]});
    try out.writeFile(io, .{ .sub_path = file, .data = wasm });
    return .{ .name = component.name, .tag = component.tag, .digest = component.digest, .layer = layer.digest, .file = file };
}

/// A token for reading without an account, as GHCR hands out.
fn getToken(arena: std.mem.Allocator, client: *std.http.Client, registry: []const u8, repository: []const u8) ![]const u8 {
    const url = try std.fmt.allocPrint(arena, "https://{s}/token?service={s}&scope=repository:{s}:pull", .{ registry, registry, repository });
    const Token = struct { token: []const u8 };
    return (try std.json.parseFromSliceLeaky(Token, arena, try get(arena, client, url, null), .{ .ignore_unknown_fields = true })).token;
}

fn get(arena: std.mem.Allocator, client: *std.http.Client, url: []const u8, token: ?[]const u8) ![]const u8 {
    var response: Io.Writer.Allocating = .init(arena);
    const authorization: std.http.Client.Request.Headers.Value = if (token) |t| .{ .override = try std.fmt.allocPrint(arena, "Bearer {s}", .{t}) } else .default;
    const result = try client.fetch(.{
        .location = .{ .url = url },
        .headers = .{ .authorization = authorization },
        .extra_headers = &.{.{ .name = "accept", .value = manifest_type ++ ", */*" }},
        .response_writer = &response.writer,
    });
    if (result.status != .ok) {
        std.log.err("{s} answered {d}", .{ url, @backingInt(result.status) });
        return error.RequestFailed;
    }
    if (response.written().len > max_bytes) return error.TooLarge;
    return response.written();
}

fn wasmLayer(arena: std.mem.Allocator, bytes: []const u8) !Manifest.Layer {
    const manifest = try std.json.parseFromSliceLeaky(Manifest, arena, bytes, .{ .ignore_unknown_fields = true });
    for (manifest.layers) |layer| {
        if (!std.mem.eql(u8, layer.mediaType, "application/wasm") and !std.mem.eql(u8, layer.mediaType, "application/vnd.wasm.content.layer.v1+wasm")) continue;
        if (layer.size > max_bytes) return error.TooLarge;
        try checkDigest(layer.digest);
        return layer;
    }
    return error.NotAComponent;
}

fn checkDigest(digest: []const u8) !void {
    const hex = std.mem.cutPrefix(u8, digest, "sha256:") orelse return error.BadDigest;
    if (hex.len != 64) return error.BadDigest;
    for (hex) |c| if (!std.ascii.isDigit(c) and (c < 'a' or c > 'f')) return error.BadDigest;
}

fn verify(bytes: []const u8, digest: []const u8) !void {
    try checkDigest(digest);
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    if (!std.mem.eql(u8, &std.fmt.bytesToHex(hash, .lower), digest["sha256:".len..])) return error.DigestMismatch;
}

test "the WebAssembly layer is found, and only with a proper digest" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const digest = "sha256:" ++ @as([64]u8, @splat('a'));
    const layer = try wasmLayer(arena, "{\"layers\":[{\"mediaType\":\"text/plain\",\"digest\":\"x\",\"size\":1},{\"mediaType\":\"application/wasm\",\"digest\":\"" ++ digest ++ "\",\"size\":5}]}");
    try std.testing.expectEqualStrings(digest, layer.digest);
    try std.testing.expectError(error.NotAComponent, wasmLayer(arena, "{\"layers\":[]}"));
    // It becomes a file name.
    try std.testing.expectError(error.BadDigest, wasmLayer(arena, "{\"layers\":[{\"mediaType\":\"application/wasm\",\"digest\":\"sha256:../../x\",\"size\":5}]}"));
}

test verify {
    try verify("", "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    try std.testing.expectError(error.DigestMismatch, verify("x", "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"));
}
