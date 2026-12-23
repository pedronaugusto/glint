// Z005: a type function no compiled root holds, named as a callable.
fn inputs(comptime Context: type) type {
    return struct {
        var ctx: Context = undefined;
    };
}
pub fn run() void {}
