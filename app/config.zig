//! Facts the pages share. `scripts/check.sh versions` checks that the
//! justfile and the workflows install this version of wazig.
pub const wazig_version = "1.0.0-beta.3";
pub const zig_version = "0.17.1";
pub const wasmtime_version = "52";

pub const site_url = "https://wazig.dev/";
pub const wazig_url = "https://github.com/wazig-dev/wazig";
pub const source_url = "https://github.com/wazig-dev/wazig.dev";
pub const release_url = wazig_url ++ "/releases/latest";
pub const changes_url = wazig_url ++ "/blob/main/wazig-changes.md";
pub const install_guide_url = wazig_url ++ "/blob/main/doc/installation.md";
pub const install_command = "ghr install wazig-dev/wazig";

pub const python_visual_url = "https://github.com/cataggar/cpython/tree/visuals-python";
pub const dotnet_visual_url = "https://github.com/cataggar/dotnet-runtime/tree/visuals-dotnet";
pub const visuals_commands =
    \\ghr install wazig-dev/zabt
    \\zabt oci pull ghcr.io/wazig-dev/visuals-python:0.1.1
    \\zabt oci pull ghcr.io/wazig-dev/visuals-dotnet:0.1.0
;
