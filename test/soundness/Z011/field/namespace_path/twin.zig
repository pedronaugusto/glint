// matrix: Z011 field: the same, through the fresh namespace
const fresh = struct {
    pub fn join() u8 {
        return 1;
    }
};
/// Deprecated: use `fresh`.
const old = fresh;
pub fn run() u8 {
    return fresh.join();
}
