// matrix: Z011 aggregate: the same, naming the current field
const Mode = union(enum) {
    fresh,
    /// Deprecated.
    retired,
};
pub fn run() Mode {
    const mode: Mode = .fresh;
    return mode;
}
