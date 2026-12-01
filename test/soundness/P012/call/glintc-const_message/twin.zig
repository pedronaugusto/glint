// P012 twin: a panic whose message is a const written as a state the caller rules out: none.
const message = "decode reached a state its caller rules out";
pub fn decode() void {
    @panic(message);
}
