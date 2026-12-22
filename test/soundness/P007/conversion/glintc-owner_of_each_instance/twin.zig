// P007: a type function's method recovering its owner from `*anyopaque`, compiled for two types:
// a pointer to one item in each.
fn Handler(comptime T: type) type {
    return struct {
        const Self = @This();
        value: T,
        fn call(ctx: *anyopaque) void {
            const self: *Self = @ptrCast(@alignCast(ctx));
            self.value = 0;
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
