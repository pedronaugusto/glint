// Z073: the reported form
pub fn show(value: u32) u32 {
    // TODO: zero has no meaning here
    return if (value == 0) 1 else value;
}
