//! Módulo `gfx` do port Madagascar: cola D3D → dxvk-native.
pub const dxvk = @import("dxvk.zig");
pub const com = @import("com.zig");
pub const shadow = @import("shadow.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
