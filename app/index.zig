const mer = @import("mer");
const h = mer.h;
const config = @import("config.zig");

pub const meta: mer.Meta = .{
    .title = "wazig",
    .description = "Wazig is an independent fork of the Zig compiler focused on WebAssembly.",
    .canonical = config.site_url,
    .extra_head = "<script type=\"module\" src=\"./web/main.js\"></script>",
};

pub fn render(req: mer.Request) mer.Response {
    return mer.render(req.allocator, h.main_el(.{ .id = "content" }, .{ demo(), about() }));
}

fn demo() h.Node {
    return h.section(.{ .class = "demo", .id = "demo", .extra = &.{.{ .name = "aria-label", .value = "Live demo" }} }, .{
        // Shown until the demo draws its first frame, and instead of it
        // where the browser has no GPU drawing or no JavaScript.
        h.div(.{ .class = "poster", .id = "poster" }, .{
            h.p(.{ .class = "poster-word", .extra = &.{.{ .name = "aria-hidden", .value = "true" }} }, "wazig"),
            h.p(.{ .class = "poster-note", .id = "poster-note" }, ""),
        }),
        h.raw(
            \\<canvas id="demo-canvas" tabindex="0" hidden aria-label="Interactive demo: a WebAssembly component spells out wazig in electric arcs. Its controls are drawn on this canvas and are not available to screen readers."></canvas>
        ),
        h.p(.{ .class = "visually-hidden", .id = "demo-status", .role = "status" }, ""),
        h.raw("<noscript><p class=\"poster-note noscript\">The demo needs JavaScript.</p></noscript>"),
    });
}

fn about() h.Node {
    return h.div(.{ .class = "text" }, .{
        h.h1(.{}, "Wazig"),
        h.p(.{ .class = "lead" }, "Wazig is an independent fork of the Zig compiler focused on WebAssembly. It is not affiliated with the upstream Zig project or the Zig Software Foundation."),

        h.h2(.{ .id = "install" }, "Install"),
        h.p(.{}, .{
            h.a(.{ .href = config.release_url }, "Version " ++ config.wazig_version),
            h.text(" is based on Zig " ++ config.zig_version ++ ". It runs on Linux, macOS, and Windows, on x86_64 and arm64. Install it with "),
            h.a(.{ .href = "https://github.com/cataggar/ghr" }, "ghr"),
            h.text(" 0.11.1 or later:"),
        }),
        h.pre(.{}, .{h.code(.{}, config.install_command)}),
        h.p(.{}, .{
            h.text("Then use "),
            h.code(.{}, "wazig"),
            h.text(" where you would use "),
            h.code(.{}, "zig"),
            h.text(". If you installed an earlier version, "),
            h.a(.{ .href = config.install_guide_url ++ "#upgrading" }, "uninstall it first"),
            h.text(". The same release has "),
            h.code(.{}, "wazigi"),
            h.text(", which runs in a WebAssembly sandbox with "),
            h.a(.{ .href = "https://wasmtime.dev/" }, "Wasmtime"),
            h.text(" " ++ config.wasmtime_version ++ "."),
        }),

        h.h2(.{ .id = "about-the-demo" }, "About the demo"),
        h.p(.{}, .{
            h.text("The electric letters are a WebAssembly component of about 20 KB, written in Zig. So are the other visuals in the gallery. They all implement "),
            h.a(.{ .href = config.source_url ++ "/blob/main/wit/visual.wit" }, "one small WIT interface"),
            h.text(", and each describes its own sliders. You can:"),
        }),
        h.ul(.{}, .{
            h.li(.{}, "drag a visual from the gallery, or drop your own .wasm component on the page"),
            h.li(.{}, "load a component from an OCI registry"),
            h.li(.{}, "edit the Zig source and compile it here, in your browser, with wazigi"),
        }),
        h.p(.{}, .{
            h.text("Components run in a worker with no access to the network or this page. The interface around them is a Zig program too, made with "),
            h.a(.{ .href = "https://github.com/cataggar/nanoui" }, "nanoui"),
            h.text("."),
        }),

        h.h2(.{ .id = "more" }, "More"),
        h.ul(.{}, .{
            h.li(.{}, .{h.a(.{ .href = config.wazig_url ++ "/blob/main/doc/installation.md" }, "Installation guide")}),
            h.li(.{}, .{h.a(.{ .href = config.wazig_url }, "Source code")}),
            h.li(.{}, .{h.a(.{ .href = config.wazig_url ++ "/issues" }, "Report a problem")}),
            h.li(.{}, .{h.a(.{ .href = config.wazig_url ++ "/security/policy" }, "Security policy")}),
        }),
    });
}
