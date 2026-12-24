const mer = @import("mer");
const h = mer.h;

pub const meta: mer.Meta = .{
    .title = "Page not found | wazig",
    .description = "This page does not exist.",
    .robots = "noindex",
};

pub fn render(req: mer.Request) mer.Response {
    return mer.render(req.allocator, h.main_el(.{ .id = "content", .class = "text" }, .{
        h.h1(.{}, "Page not found"),
        h.p(.{}, .{ h.text("Nothing is at this address. Previews of pull requests are removed when they close. "), h.a(.{ .href = "/" }, "Go to the home page"), h.text(".") }),
    }));
}
