// Z064 twin: an optional bool is no bool, and `== true` asks two things of it
pub fn run(open: ?bool, count: u8) u8 {
    return if (open == true) count else 0;
}
