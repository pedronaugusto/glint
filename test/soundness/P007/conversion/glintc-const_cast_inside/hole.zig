// P007: the constness cast away inside the recovery of an owner: a conversion of its own, one site
// with the cast written around it.
const Owner = struct { n: u32 };
pub fn f(ctx: *const anyopaque) *Owner {
    return @ptrCast(@alignCast(@constCast(ctx)));
}
