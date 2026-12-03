// matrix: Z011 call: a method called on a value through an alias its own doc marks deprecated
const L = struct {
    x: u8,
    /// Deprecated: use `last`.
    pub const getLastOrNull = last;
    pub fn last(self: L) u8 {
        return self.x;
    }
};
pub fn run(l: L) u8 {
    return l.getLastOrNull();
}
