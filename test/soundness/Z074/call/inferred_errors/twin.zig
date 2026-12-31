// Z074 twin: the same done the way the rule leaves
pub fn show(value: u32) error{Zero}!u32 {
    return if (value == 0) error.Zero else value;
}
