// Z001: a type function no compiled root holds (preflight's runner.zig `Inputs`, which only a fuzz
// build calls; aegis's ci/abi_raw.zig `Raw`) returns `type` there as anywhere: TitleCase is right.
fn Inputs(comptime Context: type) type {
    return struct {
        var ctx: Context = undefined;
    };
}
pub fn run() void {}
