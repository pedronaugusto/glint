// matrix: Z011 field: the same, the type named fresh
const New = struct { v: u8 };
/// Deprecated: use `New`.
const Old = New;
pub fn run(x: New) u8 {
    return x.v;
}
