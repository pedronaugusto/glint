// Z039 twin: a value of the caller's type, which a signed one takes below 0
pub fn negative(comptime T: type, x: T) bool {
    return x < 0;
}
pub fn run() bool {
    return negative(u32, 1);
}
