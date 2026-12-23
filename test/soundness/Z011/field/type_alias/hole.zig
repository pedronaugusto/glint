// matrix: Z011 field: a field read of a value whose type is named through an alias its own doc marks deprecated
const New = struct { v: u8 };
/// Deprecated: use `New`.
const Old = New;
pub fn run(x: Old) u8 {
    return x.v;
}
