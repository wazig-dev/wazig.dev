//! Builds the site into zig-out/site. Run `just` for the usual commands.
const std = @import("std");
const nanoui = @import("nanoui");

const Site = *std.Build.Step.WriteFile;

pub fn build(b: *std.Build) void {
    const preview = b.option(bool, "preview", "Build a pull request preview: search engines are told not to index it") orelse false;

    const test_step = b.step("test", "Run the unit tests");
    const browser_tests = b.step("browser-tests", "Build what the browser tests need besides the site");

    // Every file of the site, in one directory.
    const site = b.addWriteFiles();
    b.installDirectory(.{ .source_dir = site.getDirectory(), .install_dir = .prefix, .install_subdir = "site" });

    addPages(b, site, preview);
    addServer(b, site, test_step, browser_tests);
    addComponents(b, site, test_step, browser_tests);
    addDemo(b, site, test_step);
    addCompiler(b, site);
    addMirror(b, site, test_step);
}

/// The HTML pages, and the files they use.
fn addPages(b: *std.Build, site: Site, preview: bool) void {
    const mer = b.dependency("merjs", .{}).module("mer");
    const pages = b.createModule(.{ .root_source_file = b.path("app/site.zig") });
    pages.addImport("mer", mer);
    const render = b.addExecutable(.{ .name = "render-site", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/render_site.zig"),
        .target = b.graph.host,
        .optimize = .debug,
        .link_libc = true,
        .imports = &.{ .{ .name = "mer", .module = mer }, .{ .name = "site", .module = pages } },
    }) });
    const run = b.addRunArtifact(render);
    _ = site.addCopyDirectory(run.addOutputDirectoryArg("pages"), "", .{});
    if (preview) run.addArg("--preview");
    _ = site.addCopyDirectory(b.path("public"), "", .{});
    _ = site.addCopyDirectory(b.path("web"), "web", .{});
}

/// `serve`: the local server, which the browser tests use too.
fn addServer(b: *std.Build, site: Site, test_step: *std.Build.Step, browser_tests: *std.Build.Step) void {
    const module = b.createModule(.{
        .root_source_file = b.path("tools/serve.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });
    const serve = b.addExecutable(.{ .name = "serve", .root_module = module });
    browser_tests.dependOn(&b.addInstallArtifact(serve, .{}).step);

    const run = b.addRunArtifact(serve);
    run.addDirectoryArg(site.getDirectory());
    run.addPassthruArgs();
    b.step("serve", "Build the site and serve it locally").dependOn(&run.step);

    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);
}

const Component = struct { name: []const u8, world: []const u8 };

const components = [_]Component{
    .{ .name = "electric", .world = "visual-generator" },
    .{ .name = "harmonograph", .world = "visual-generator" },
    .{ .name = "plasma", .world = "visual-generator" },
    .{ .name = "kaleidoscope", .world = "visual-effect" },
    .{ .name = "prism", .world = "visual-effect" },
};

/// The visual components, and the sources the page's editor starts from.
fn addComponents(b: *std.Build, site: Site, test_step: *std.Build.Step, browser_tests: *std.Build.Step) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .wasip2,
        .cpu_features_add = std.Target.wasm.featureSet(&.{.simd128}),
    });
    for (components) |component| {
        const source = b.path(b.fmt("components/{s}.zig", .{component.name}));
        const wasm = addComponent(b, source, target, component);
        _ = site.addCopyFile(wasm, b.fmt("components/{s}.wasm", .{component.name}));
        _ = site.addCopyFile(source, b.fmt("components/{s}.zig", .{component.name}));
    }
    _ = site.addCopyFile(b.path("components/sdk.zig"), "components/sdk.zig");
    _ = site.addCopyFile(b.path("wit/visual.wit"), "components/visual.wit");

    for ([_][]const u8{ "hang", "crash" }) |name| {
        const wasm = addComponent(b, b.path(b.fmt("tests/components/{s}.zig", .{name})), target, .{ .name = name, .world = "visual-generator" });
        browser_tests.dependOn(&b.addInstallFile(wasm, b.fmt("tests/{s}.wasm", .{name})).step);
    }

    const electric = componentModule(b, b.path("components/electric.zig"), b.graph.host, .safe);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = electric })).step);
}

fn addComponent(b: *std.Build, source: std.Build.LazyPath, target: std.Build.ResolvedTarget, component: Component) std.Build.LazyPath {
    const exe = b.addExecutable(.{ .name = component.name, .root_module = componentModule(b, source, target, .small) });
    exe.entry = .disabled;
    exe.wasi_exec_model = .reactor;
    exe.stack_size = 128 * 1024;
    exe.wit_path = b.path("wit/visual.wit");
    exe.wit_world = component.world;
    return exe.getEmittedBin();
}

fn componentModule(b: *std.Build, source: std.Build.LazyPath, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const sdk = b.createModule(.{
        .root_source_file = b.path("components/sdk.zig"),
        .target = target,
        .optimize = optimize,
        .single_threaded = true,
    });
    return b.createModule(.{
        .root_source_file = source,
        .target = target,
        .optimize = optimize,
        .single_threaded = true,
        .imports = &.{.{ .name = "sdk", .module = sdk }},
    });
}

/// The demo's interface: a nanoui program, and nanoui's own browser modules.
fn addDemo(b: *std.Build, site: Site, test_step: *std.Build.Step) void {
    const target = b.resolveTargetQuery(nanoui.web.wasmTargetQuery(true));
    const web = b.dependency("nanoui", .{ .target = target, .optimize = .small });
    const exe = b.addExecutable(.{ .name = "demo", .root_module = b.createModule(.{
        .root_source_file = b.path("demo/src/main.zig"),
        .target = target,
        .optimize = .small,
        .single_threaded = true,
        .link_libc = true,
        .strip = true,
        .imports = &.{.{ .name = "nanoui", .module = web.module("nanoui") }},
    }) });
    exe.root_module.addAnonymousImport("font", .{ .root_source_file = b.path("demo/fonts/JetBrainsMono.ttf") });
    exe.rdynamic = true;
    _ = site.addCopyFile(exe.getEmittedBin(), "demo/demo.wasm");
    for ([_][]const u8{ "nanoui", "gpu", "gpu_timing", "webgl2", "webgl2_pass", "external", "images", "wasi", "js", "rpc", "host", "input" }) |name| {
        _ = site.addCopyFile(web.path(b.fmt("src/web/{s}.js", .{name})), b.fmt("demo/{s}.js", .{name}));
    }

    // The page downloads all of this, so it carries the licenses too.
    _ = site.addCopyFile(web.path("LICENSE"), "licenses/nanoui.txt");
    _ = site.addCopyFile(web.path("THIRD_PARTY_NOTICES.md"), "licenses/nanoui-third-party.md");
    _ = site.addCopyDirectory(web.path("third_party/licenses"), "licenses/nanoui-third-party", .{});
    _ = site.addCopyFile(b.path("demo/fonts/OFL.txt"), "licenses/JetBrainsMono-OFL.txt");

    const native = b.dependency("nanoui", .{ .target = b.graph.host, .optimize = .safe, .backend = .none });
    const tests = b.createModule(.{
        .root_source_file = b.path("demo/src/tests.zig"),
        .target = b.graph.host,
        .optimize = .safe,
        .imports = &.{.{ .name = "nanoui", .module = native.module("nanoui") }},
    });
    tests.addAnonymousImport("font", .{ .root_source_file = b.path("demo/fonts/JetBrainsMono.ttf") });
    tests.addAnonymousImport("electric", .{ .root_source_file = b.path("components/electric.zig") });
    tests.addImport("electric_component", componentModule(b, b.path("components/electric.zig"), b.graph.host, .safe));
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = tests })).step);
}

/// wazigi for browsers, if `just compiler` has made it. Without it, the page
/// says that this build has no compiler.
fn addCompiler(b: *std.Build, site: Site) void {
    if (exists(b, ".compiler/stamp")) _ = site.addCopyDirectory(b.path(".compiler"), "compiler", .{ .exclude_extensions = &.{"stamp"} });
}

/// Copies of components from GHCR, if `just mirror` has made them.
fn addMirror(b: *std.Build, site: Site, test_step: *std.Build.Step) void {
    if (exists(b, ".oci/index.json")) {
        _ = site.addCopyDirectory(b.path(".oci"), "oci", .{});
    } else {
        _ = site.add("oci/index.json", "{ \"components\": [] }\n");
    }

    const module = b.createModule(.{
        .root_source_file = b.path("tools/mirror.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });
    const mirror = b.addExecutable(.{ .name = "mirror", .root_module = module });
    test_step.dependOn(&mirror.step);
    const run = b.addRunArtifact(mirror);
    run.addFileArg(b.path("components/registry.zon"));
    run.addPassthruArgs();
    b.step("mirror", "Download the components of components/registry.zon").dependOn(&run.step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);
}

fn exists(b: *std.Build, path: []const u8) bool {
    b.dependOnDirectoryContents(b.path("."));
    b.root.access(b.graph.io, path, .{}) catch return false;
    return true;
}
