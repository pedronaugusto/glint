// matrix: Z011 aggregate: an enum literal naming a payload-free union field its doc comment deprecates
const Mode = union(enum) {
    fresh,
    /// Deprecated.
    retired,
};
pub fn run() Mode {
    const mode: Mode = .retired;
    return mode;
}
