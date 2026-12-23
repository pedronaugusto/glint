// matrix: Z011 branch: an if expression that chooses between two current functions, called
/// Deprecated: use `fresh`.
fn old() void {}
fn fresh() void {}
fn other() void {}
pub fn run(c: bool) void {
    const f = if (c) &fresh else &other;
    f();
}
