// P007: the same function giving an optional many-item pointer, whose length nothing knows.
const Owner = struct { value: u32 };
const Handle = struct { context: *anyopaque, tag: *const u8 };
const own: u8 = 0;
fn of(handle: *Handle) ?[*]Owner {
    if (handle.tag != &own) return null;
    return @ptrCast(@alignCast(handle.context));
}
pub fn f(handle: *Handle) u32 {
    const owner = of(handle) orelse return 0;
    _ = owner;
    return 1;
}
