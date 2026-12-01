// A007: std's lock reached by @field with a name an inline for computes over std.Io's
// declarations: counted, never a pass.
const aegis = @import("aegis");
const std = @import("std");
fn pick() type {
    inline for (comptime std.meta.declarations(std.Io)) |name| {
        if (comptime std.mem.eql(u8, name, "Mutex")) return @field(std.Io, name);
    }
    return void;
}
pub const Lock = pick();
