// Z056: the reported form
pub fn settle(done: bool, late: *bool) void {
    if (done) {} else late.* = true;
}
