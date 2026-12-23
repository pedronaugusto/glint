// P007: a type function's method casting `*anyopaque` to a many-item pointer, whose length no
// instance knows.
fn Handler(comptime T: type) type {
    return struct {
        const Self = @This();
        value: T,
        fn call(ctx: *anyopaque) void {
            const items: [*]T = @ptrCast(@alignCast(ctx));
            _ = items;
        }
        fn run(self: *Self) void {
            call(self);
        }
    };
}
pub fn f(a: *Handler(u32), b: *Handler(u64)) void {
    a.run();
    b.run();
}
