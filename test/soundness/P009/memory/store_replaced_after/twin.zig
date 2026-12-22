// P009 twin: the global holds what it held before on every way out of the call
var current: ?*u32 = null;
fn work(n: u32) error{Zero}!void {
    if (n == 0) return error.Zero;
}
pub fn run(n: u32) error{Zero}!void {
    var context: u32 = n;
    context += 1;
    const previous = current;
    current = &context;
    const result = work(n);
    current = previous;
    return result;
}
