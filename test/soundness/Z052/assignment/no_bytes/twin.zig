// Z052 twin: a constant of a type that holds no byte has none to read undefined.
const Context = struct {
    pub fn hash(_: Context, n: u32) u32 {
        return n;
    }
};
pub fn hashed(n: u32) u32 {
    const context: Context = undefined;
    return context.hash(n);
}
pub fn nothing() [0]u8 {
    const none: [0]u8 = undefined;
    return none;
}
