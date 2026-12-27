// Z064: a bool compared with the value it has where it holds
pub fn run(open: bool, count: u8) u8 {
    return if (open) count else 0;
}
