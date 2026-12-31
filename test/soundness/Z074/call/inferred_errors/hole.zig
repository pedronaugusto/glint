// Z074: the reported form
pub fn show(value: u32) !u32 {
    return if (value == 0) error.Zero else value;
}
