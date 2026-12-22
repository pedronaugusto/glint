// A004 twin: a tag spelled like the const local that holds the bare value is no use of it.
const aegis = @import("aegis");
const Kind = enum { count, text };
pub fn f(a: aegis.int.Checked(u32), kind: Kind) u64 {
    const count = a.raw();
    if (kind == .count) return 0;
    return widened(count);
}
fn widened(x: u32) u64 {
    return x;
}
