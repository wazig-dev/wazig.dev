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
        h.p(.{}, "The major changes from Zig:"),
        h.ul(.{}, .{
            h.li(.{}, .{
                h.strong(.{}, "Targets for WASI 0.2 and 0.3."),
                h.text(" "),
                h.code(.{}, "wasm32-wasip2"),
                h.text(" and "),
                h.code(.{}, "wasm32-wasip3"),
                h.text(" build WebAssembly components, for your own WIT interfaces too. There are 64-bit versions of both."),
            }),
            h.li(.{}, .{
                h.strong(.{}, "Its own WebAssembly linker."),
                h.text(" It is the default instead of LLD, and supports LTO, debug information, and shared libraries."),
            }),
            h.li(.{}, .{
                h.strong(.{}, "WASI SDK compatibility."),
                h.text(" Wazig can take the place of the WASI SDK in C and C++ builds, with C++ exceptions."),
            }),
            h.li(.{}, .{
                h.strong(.{}, "Python and .NET components."),
                h.text(" Both can be built for WASI 0.3. This is experimental."),
            }),
            h.li(.{}, .{
                h.strong(.{}, "A compiler that runs as WebAssembly."),
                h.text(" The demo above uses it to compile in your browser."),
            }),
        }),
        h.p(.{}, .{
            h.text("See "),
            h.a(.{ .href = config.changes_url }, "all changes"),
            h.text(" for details."),
        }),

        h.h2(.{ .id = "install" }, "Install"),
        h.p(.{}, .{
            h.text("The "),
            h.a(.{ .href = config.release_url }, "latest release"),
            h.text(" is a beta, based on Zig " ++ config.zig_version ++ ". It runs on Linux, macOS, and Windows, on x86_64 and arm64. Install it with "),
            h.a(.{ .href = "https://github.com/cataggar/ghr" }, "ghr"),
            h.text(" 0.11.1 or later:"),
        }),
        h.pre(.{}, .{h.code(.{}, config.install_command)}),
        h.p(.{}, .{
            h.text("Then use "),
            h.code(.{}, "wazig"),
            h.text(" where you would use "),
            h.code(.{}, "zig"),
            h.text(". If you have version 1.0.0-beta.1, "),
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
            h.li(.{}, "edit the Zig source and compile it here, in your browser, with wazigi"),
        }),
        h.p(.{}, .{
            h.text("Components run in a worker with no access to the network or this page. The interface around them is a Zig program too, made with "),
            h.a(.{ .href = "https://github.com/cataggar/nanoui" }, "nanoui"),
            h.text("."),
        }),

        h.h2(.{ .id = "write-a-visual" }, "Write your own visuals"),
        h.p(.{}, "The quickest way is the Compile tab of the demo: change the Zig source, and see the result as you type."),
        h.p(.{}, "Other languages work too. Wazig helps to build these two components:"),
        h.ul(.{}, .{
            h.li(.{}, .{
                h.a(.{ .href = config.python_visual_url }, "Python"),
                h.text(": the Python logo as a swarm of dots"),
            }),
            h.li(.{}, .{
                h.a(.{ .href = config.dotnet_visual_url }, ".NET"),
                h.text(": a net that moves in the wind, in C#"),
            }),
        }),
        h.p(.{}, .{
            h.text("To try them, download both with "),
            h.a(.{ .href = "https://github.com/wazig-dev/zabt" }, "zabt"),
            h.text(":"),
        }),
        h.pre(.{}, .{h.code(.{}, config.visuals_commands)}),
        h.p(.{}, .{
            h.text("Then drag and drop "),
            h.code(.{}, "visuals-python.wasm"),
            h.text(" and "),
            h.code(.{}, "visuals-dotnet.wasm"),
            h.text(" onto the demo, or select "),
            h.strong(.{}, "Choose a .wasm file"),
            h.text(" in its gallery. To write your own, start from the source of either one."),
        }),

        h.h2(.{ .id = "more" }, "More"),
        h.ul(.{}, .{
            h.li(.{}, .{h.a(.{ .href = config.install_guide_url }, "Installation guide")}),
            h.li(.{}, .{h.a(.{ .href = config.wazig_url }, "Source code")}),
            h.li(.{}, .{h.a(.{ .href = config.wazig_url ++ "/issues" }, "Report a problem")}),
            h.li(.{}, .{h.a(.{ .href = config.wazig_url ++ "/security/policy" }, "Security policy")}),
        }),
    });
}
