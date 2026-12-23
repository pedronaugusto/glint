// A004: Count's bare value, its holder an inline method's result read through a field, in code
// the program's and its tests' compilations both hold, handed on whole: none.
const aegis = @import("aegis");
const N = aegis.units.Count(struct {}, u32);
const S = struct {
    fresh: aegis.Atomic(N),
};
pub fn f(s: *S) u32 {
    return s.fresh.load(.monotonic).raw();
}
test {
    var s: S = .{ .fresh = .init(.fromRaw(0)) };
    _ = f(&s);
}
