// matrix: Z011 field: a function read through a namespace alias its own doc marks deprecated
const fresh = struct {
    pub fn join() u8 {
        return 1;
    }
};
/// Deprecated: use `fresh`.
const old = fresh;
pub fn run() u8 {
    return old.join();
}
