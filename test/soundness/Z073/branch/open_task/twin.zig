// Z073 twin: the same done the way the rule leaves
pub fn show(value: u32) u32 {
    // TODO(#12): zero has no meaning here
    return if (value == 0) 1 else value;
}
