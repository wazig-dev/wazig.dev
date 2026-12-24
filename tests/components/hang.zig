//! Draws one frame, then never comes back from the next.
const sdk = @import("sdk");

const Impl = struct {
    pub fn describe() sdk.ComponentInfo {
        return .{ .id = "hang", .title = "Hanging visual", .summary = "", .role = .generator, .preferred_output = .vector_scene, .params = &.{} };
    }

    pub fn renderVector(_: sdk.FrameContext) []const sdk.Shape {
        frames += 1;
        while (frames > 1) asm volatile ("");
        return &.{};
    }

    pub fn renderPixels(_: sdk.FrameContext) sdk.PixelFrame {
        return .{ .width = 0, .height = 0, .rgba = &.{} };
    }
};

var frames: u32 = 0;

pub const panic = sdk.panic;
pub const cabi_realloc = sdk.cabiReallocExport;

comptime {
    sdk.exportSource(Impl);
}
