// Z036 twin: each body hands on where it is written, a line of its own.
const std = @import("std");
fn note(at: std.lang.SourceLocation) u32 {
    return at.line;
}
pub fn trace(first: bool) u32 {
    if (first) {
        return note(@src());
    } else {
        return note(@src());
    }
}
