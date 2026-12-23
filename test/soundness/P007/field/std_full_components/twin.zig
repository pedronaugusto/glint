// P007: a field of std's full.VarDecl's components, the local an optional's unwrap of a std
// method's result: a u32, no pointer (preflight's deprecations).
const std = @import("std");
pub fn f(tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index) ?u32 {
    const decl = tree.fullVarDecl(node) orelse return null;
    _ = decl.ast.init_node.unwrap() orelse return null;
    return decl.ast.mut_token + 1;
}
