// P009: the frame's address in a global, put back after a call whose error returns before it
var current: ?*u32 = null;
fn work(n: u32) error{Zero}!void {
    if (n == 0) return error.Zero;
}
pub fn run(n: u32) error{Zero}!void {
    var context: u32 = n;
    context += 1;
    const previous = current;
    current = &context;
    try work(n);
    current = previous;
}
