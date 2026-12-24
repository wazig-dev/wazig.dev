//! Every page of the site. `tools/render_site.zig` writes them as HTML files.
const mer = @import("mer");
const index = @import("index.zig");
const not_found = @import("404.zig");

pub const layout = @import("layout.zig").wrap;

pub const routes: []const mer.Route = &.{
    .{ .path = "/", .render = index.render, .meta = index.meta, .prerender = true },
    .{ .path = "/404", .render = not_found.render, .meta = not_found.meta, .prerender = true },
};
