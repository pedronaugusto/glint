// P007: an owner recovered from `*anyopaque`, or null where the handle is another's: `?*Owner` is a
// pointer to one item.
const Owner = struct { value: u32 };
const Handle = struct { context: *anyopaque, tag: *const u8 };
const own: u8 = 0;
fn of(handle: *Handle) ?*Owner {
    if (handle.tag != &own) return null;
    return @ptrCast(@alignCast(handle.context));
}
pub fn f(handle: *Handle) u32 {
    const owner = of(handle) orelse return 0;
    return owner.value;
}
