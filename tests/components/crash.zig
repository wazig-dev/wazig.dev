//! Crashes as soon as it has to draw.
const sdk = @import("sdk");

const Impl = struct {
    pub fn describe() sdk.ComponentInfo {
        return .{ .id = "crash", .title = "Crashing visual", .summary = "", .role = .generator, .preferred_output = .vector_scene, .params = &.{} };
    }

    pub fn renderVector(_: sdk.FrameContext) []const sdk.Shape {
        @trap();
    }

    pub fn renderPixels(_: sdk.FrameContext) sdk.PixelFrame {
        return .{ .width = 0, .height = 0, .rgba = &.{} };
    }
};

pub const panic = sdk.panic;
pub const cabi_realloc = sdk.cabiReallocExport;

comptime {
    sdk.exportSource(Impl);
}
