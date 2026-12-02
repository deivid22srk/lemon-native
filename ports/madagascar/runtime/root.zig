//! Módulo `runtime` do port Madagascar: shims Win32 + memória do guest.
pub const guest = @import("guest.zig");
pub const imports = @import("imports.zig");
pub const kernel32 = @import("kernel32.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
