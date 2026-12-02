//! Módulo `runtime` do port Madagascar: shims Win32 + memória do guest.
pub const guest = @import("guest.zig");
pub const imports = @import("imports.zig");
pub const kernel32 = @import("kernel32.zig");
pub const shim_dispatch = @import("shim_dispatch.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
