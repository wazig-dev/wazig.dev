//! Builds the site into zig-out/site. Run `just` for the usual commands.
const std = @import("std");

const Site = *std.Build.Step.WriteFile;

pub fn build(b: *std.Build) void {
    const preview = b.option(bool, "preview", "Build a pull request preview: search engines are told not to index it") orelse false;

    const test_step = b.step("test", "Run the unit tests");

    // Every file of the site, in one directory.
    const site = b.addWriteFiles();
    b.installDirectory(.{ .source_dir = site.getDirectory(), .install_dir = .prefix, .install_subdir = "site" });

    addPages(b, site, preview);
    addServer(b, site, test_step);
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
fn addServer(b: *std.Build, site: Site, test_step: *std.Build.Step) void {
    const module = b.createModule(.{
        .root_source_file = b.path("tools/serve.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });
    const serve = b.addExecutable(.{ .name = "serve", .root_module = module });
    b.step("serve-tool", "Build the local server into zig-out/bin").dependOn(&b.addInstallArtifact(serve, .{}).step);

    const run = b.addRunArtifact(serve);
    run.addDirectoryArg(site.getDirectory());
    run.addPassthruArgs();
    b.step("serve", "Build the site and serve it locally").dependOn(&run.step);

    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);
}
