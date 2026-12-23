// matrix: Z011 call: the same, calling the method by its fresh name
const L = struct {
    x: u8,
    /// Deprecated: use `last`.
    pub const getLastOrNull = last;
    pub fn last(self: L) u8 {
        return self.x;
    }
};
pub fn run(l: L) u8 {
    return l.last();
}
