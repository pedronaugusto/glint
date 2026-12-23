// Z001: a function no compiled root holds that returns a value, named as a type function.
fn Inputs(comptime Context: type) void {
    var ctx: Context = undefined;
    _ = &ctx;
}
pub fn run() void {}
