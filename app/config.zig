//! Facts the pages share. `scripts/check.sh versions` checks that the
//! justfile and the workflows install this version of wazig.
pub const wazig_version = "1.0.0-beta.2";
pub const zig_version = "0.17.1";
pub const wasmtime_version = "52";

pub const site_url = "https://wazig.dev/";
pub const wazig_url = "https://github.com/wazig-dev/wazig";
pub const source_url = "https://github.com/wazig-dev/wazig.dev";
pub const release_url = wazig_url ++ "/releases/tag/v" ++ wazig_version;
pub const install_guide_url = wazig_url ++ "/blob/v" ++ wazig_version ++ "/doc/installation.md";
pub const install_command = "ghr install wazig-dev/wazig@v" ++ wazig_version;
