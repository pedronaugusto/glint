// Z053 twin: the errdefer is a test's, which may fail, inside a function that may not.
fn note() void {}
pub fn holder() type {
    return struct {
        test {
            errdefer note();
            return error.Failed;
        }
    };
}
