// P012: a panic whose message is a const written as an unfinished marker: a finding.
const message = "TODO: decode";
pub fn decode() void {
    @panic(message);
}
