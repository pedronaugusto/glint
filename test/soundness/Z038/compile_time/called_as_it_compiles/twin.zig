// Z038 twin: a table made as the program compiles is in no thread's stack.
fn ones() [1 << 17]u8 {
    @setEvalBranchQuota(1 << 18);
    var table: [1 << 17]u8 = undefined;
    @memset(&table, 1);
    return table;
}
const made = ones();
pub fn at(i: usize) u8 {
    return made[i];
}
