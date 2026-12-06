// A001: a guard held in a field whose type a file's lock order makes (`Locks.Ordered`, `Locks` the
// type a comptime call returns), read through its own API: none.
const std = @import("std");
const aegis = @import("aegis");
const Locks = aegis.Order(&.{
    .{ .name = "outer" },
    .{ .name = "inner", .after = &.{0} },
});
pub const Holder = struct {
    state: Locks.Ordered(aegis.BlockingGuarded(u32), 1) = .init(.init(0)),

    pub fn bump(h: *Holder, io: std.Io) void {
        var order: Locks.Context = .{};
        var held = h.state.acquireOrderedUncancelable(io, &order);
        defer held.deinit(io);
        held.value().* += 1;
    }
};
