// Z011 twin: a comment whose first word describes what the function counts deprecates nothing.
/// Deprecated names a file still spells.
pub fn spelled(text: []const u8) usize {
    return text.len;
}
pub fn run(text: []const u8) usize {
    return spelled(text);
}
