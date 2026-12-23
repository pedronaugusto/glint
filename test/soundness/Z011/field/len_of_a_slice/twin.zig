// matrix: Z011 field: the slice's own `len`, whose element declares a deprecated one
const Item = struct {
    size: u32,
    /// Deprecated: use `size`.
    len: u32,
};
pub fn run(items: []const Item) usize {
    return items.len;
}
