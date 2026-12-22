// P007: the owner recovered as constant as it was handed over.
const Owner = struct { n: u32 };
pub fn f(ctx: *const anyopaque) *const Owner {
    return @ptrCast(@alignCast(ctx));
}
