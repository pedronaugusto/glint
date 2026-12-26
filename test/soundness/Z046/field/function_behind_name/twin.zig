// Z046 twin: a field that holds a function is camelCase, its type written behind a name or not.
const Callback = *const fn (u8) void;
pub const Watcher = struct {
    onEvent: Callback,
    onEnd: ?Callback,
};
