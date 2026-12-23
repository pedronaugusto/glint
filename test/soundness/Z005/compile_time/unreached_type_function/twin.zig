// Z005: a type function no compiled root holds, named as one.
fn Inputs(comptime Context: type) type {
    return struct {
        var ctx: Context = undefined;
    };
}
pub fn run() void {}
