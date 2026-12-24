//! Writes the site's pages as HTML files: render-site <output dir> [--preview]
//!
//! merjs's own prerenderer deletes and refills `dist/` in the working
//! directory. This writes to the directory it is given, so that the build
//! system can cache the result.
const std = @import("std");
const mer = @import("mer");
const site = @import("site");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) return error.MissingOutputDirectory;
    const preview = args.len > 2 and std.mem.eql(u8, args[2], "--preview");

    var out = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[1], .{});
    defer out.close(init.io);

    mer.h.setRenderAllocator(arena);
    for (site.routes) |route| {
        const response = route.render(mer.Request.init(arena, .GET, route.path));
        if (response.status != .ok) return error.PageFailed;
        var meta = route.meta;
        if (preview) {
            meta.robots = "noindex";
            meta.canonical = null;
        }
        const name = if (std.mem.eql(u8, route.path, "/")) "index.html" else try std.fmt.allocPrint(arena, "{s}.html", .{route.path[1..]});
        try out.writeFile(init.io, .{ .sub_path = name, .data = site.layout(arena, route.path, response.body, meta) });
    }
}
