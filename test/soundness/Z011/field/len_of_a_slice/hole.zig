// matrix: Z011 field: a deprecated field named `len`, read of an element of a slice
const Item = struct {
    size: u32,
    /// Deprecated: use `size`.
    len: u32,
};
pub fn run(items: []const Item) u32 {
    return items[0].len;
}
