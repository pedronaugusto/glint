// A007: @field with a name an inline for computes over a container that declares nothing std's
// locks are: none.
const aegis = @import("aegis");
const std = @import("std");
const Mine = struct {
    pub const Plain = u8;
    pub const Other = u16;
};
fn pick() type {
    inline for (comptime std.meta.declarations(Mine)) |name| {
        if (comptime std.mem.eql(u8, name, "Plain")) return @field(Mine, name);
    }
    return void;
}
pub const Kind = pick();
