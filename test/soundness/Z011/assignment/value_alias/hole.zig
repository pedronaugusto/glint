// matrix: Z011 assignment: a value read through a constant its own doc marks deprecated
const fresh_max: u8 = 3;
/// Deprecated: use `fresh_max`.
const max = fresh_max;
pub fn run() u8 {
    const limit = max;
    return limit;
}
