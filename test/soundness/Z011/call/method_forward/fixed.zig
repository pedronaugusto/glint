// matrix: Z011 call: a method called on a value, deprecated and only forwarding to the method its doc names
const R = struct {
    x: u8,
    /// Deprecated, use `two`.
    pub fn one(r: *R, p: u8, a: u8) void {
        r.two(a, .{ .p = p });
    }
    pub fn two(r: *R, a: u8, o: struct { p: u8 }) void {
        r.x = a + o.p;
    }
};
pub fn run(r: *R) void {
    r.two(2, .{ .p = 1 });
}
