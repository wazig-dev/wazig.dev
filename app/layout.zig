//! The document around every page.
const std = @import("std");
const mer = @import("mer");
const config = @import("config.zig");

/// The demo loads WebAssembly, and fetches components from any registry a
/// visitor names. Everything else comes from this site.
const content_security_policy =
    "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; connect-src 'self' https:; " ++
    "img-src 'self' data:; object-src 'none'; base-uri 'none'; form-action 'none'";

pub fn wrap(allocator: std.mem.Allocator, path: []const u8, body: []const u8, meta: mer.Meta) []const u8 {
    return document(allocator, path, body, meta) catch @panic("out of memory");
}

fn document(allocator: std.mem.Allocator, path: []const u8, body: []const u8, meta: mer.Meta) ![]const u8 {
    // GitHub Pages shows 404.html at any path, so its links can't be relative.
    const root = if (std.mem.eql(u8, path, "/404")) "/" else "./";
    var out: std.Io.Writer.Allocating = .init(allocator);
    const w = &out.writer;
    try w.print(
        \\<!doctype html>
        \\<html lang="en">
        \\<head>
        \\<meta charset="utf-8">
        \\<meta name="viewport" content="width=device-width, initial-scale=1">
        \\<meta http-equiv="Content-Security-Policy" content="{s}">
        \\<title>{s}</title>
        \\<meta name="description" content="{s}">
        \\<meta property="og:title" content="{s}">
        \\<meta property="og:description" content="{s}">
        \\<meta property="og:type" content="website">
        \\<meta name="color-scheme" content="light dark">
        \\
    , .{ content_security_policy, meta.title, meta.description, meta.title, meta.description });
    if (meta.canonical) |url| try w.print("<link rel=\"canonical\" href=\"{s}\">\n", .{url});
    if (meta.robots) |robots| try w.print("<meta name=\"robots\" content=\"{s}\">\n", .{robots});
    try w.print(
        \\<link rel="icon" href="{s}favicon.svg" type="image/svg+xml">
        \\<link rel="stylesheet" href="{s}site.css">
        \\
    , .{ root, root });
    if (meta.extra_head) |extra| try w.print("{s}\n", .{extra});
    try w.print(
        \\</head>
        \\<body>
        \\<a class="skip-link" href="#content">Skip to content</a>
        \\<header class="site-header">
        \\<a class="brand" href="{s}">wazig</a>
        \\<nav aria-label="Main">
        \\<a href="{s}#install">Install</a>
        \\<a href="{s}">GitHub</a>
        \\</nav>
        \\</header>
        \\{s}
        \\<footer class="site-footer">
        \\<p>Built with wazig {s}. <a href="{s}">Source of this site</a>. <a href="{s}licenses.txt">Licenses</a>.</p>
        \\</footer>
        \\</body>
        \\</html>
        \\
    , .{ root, root, config.wazig_url, body, config.wazig_version, config.source_url, root });
    return out.written();
}
