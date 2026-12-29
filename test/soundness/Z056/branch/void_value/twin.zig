// Z056 twin: the value of the if is what the function returns, and `{}` is that value
pub fn settle(done: bool) error{Late}!void {
    return if (done) {} else error.Late;
}
