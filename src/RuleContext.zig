//! Shared contract used by built-in and compiled project rules.
const std = @import("std");
const aegis = @import("aegis");
const binding = @import("binding.zig");
const Project = @import("Project.zig");
const Ast = std.zig.Ast;
const Typed = @import("Typed.zig");
const syntax = @import("syntax.zig");
const Model = @import("Model.zig");
const PackageRules = @import("PackageRules.zig");
const rules = @import("Rule.zig");
const Report = @import("Report.zig");
const RuleContext = @This();

allocator: std.mem.Allocator,
/// An allocator that frees, under `allocator` (the run's arena, which keeps all it gives until the
/// run ends): what a rule makes and drops within its own work, a scratch arena among them, is
/// made on it, so dropping it gives the memory back.
backing: std.mem.Allocator = std.heap.page_allocator,
project: *const Project,
file: Project.FileId,
config: rules.Config,
/// Whether `config`'s `test_inputs` name the file (`Config.testInput`), asked once for the file:
/// `inTest` is asked of every site a rule judges.
test_input: bool,
/// The run's types, behind this context: a rule asks through its methods, the one door, and none
/// of them hands the run's reader out, so a rule that reaches it itself does not compile (`hold`).
held: *Typed.Door,
definitions: []const rules.Definition,
sink: *Sink,
/// The run's compiled rules.
compiled: []const Rule = &.{},

pub const Error = Typed.Error || Project.QueryError || error{ AmbiguousSuppression, InvalidSelection };

/// The run's types, held for a context: what its runner gives `held`, their door, from which only
/// this file gets them back. Only the compilation's (`Typed.Types.compiled`): no finding rests on
/// a type the compiler did not establish.
pub fn hold(run: *Typed) *Typed.Door {
    aegis.assert.invariant(run.types == .compiled, "a rule reads the compilation's types alone");
    return &run.door;
}
fn typed(self: *const RuleContext) *Typed {
    return @alignCast(@fieldParentPtr("door", self.held));
}

/// The system whose types the rules read now, as each is judged apart (`Runner.judge`); null
/// where the run has no compiled roots, or roots that name none.
pub fn system(self: *const RuleContext) ?std.Target.Os.Tag {
    const roots = self.typed().compiled;
    return if (roots.len == 0) null else roots[0].system;
}

/// Makes `allocator` the run's own (`Typed.gpa`) and returns the one it was: what a function
/// that fills a `memo` computes, its callees' memory among it, is kept for the run, as a
/// rule's own memory for one file is given back when the rule is done with the file. Restored
/// on the way out: `const rule_memory = c.keep(); defer c.allocator = rule_memory;`.
pub fn keep(self: *RuleContext) std.mem.Allocator {
    const own = self.allocator;
    self.allocator = self.typed().gpa;
    return own;
}
/// Where a rule's findings go. Its owner embeds it in its own state and gets that back from
/// the sink a callback is given with `@fieldParentPtr`.
pub const Sink = struct {
    diagnostic: *const fn (*Sink, rules.Rule, u32, u32, []const u8, []const Report.Span, []const Report.Edit) Error!void,
    /// A run error of the checked file: a configuration that names nothing there.
    refuse: *const fn (*Sink, []const u8) Error!void,
    /// The configuration another selected file is checked with.
    config: *const fn (*Sink, Project.FileId) rules.Config,
    /// Whether a finding of the rule at the offset would be suppressed, asked without using
    /// a suppression: a rule that leaves a finding to another (D001's container for what it
    /// holds) leaves it only where that one is reported. A sink that suppresses nothing says no.
    suppresses: *const fn (*Sink, rules.Rule, u32) bool = suppressesNothing,
    /// A site of the rule at the offset that is outside its language (`binding.Unknown.meaning`):
    /// counted per rule, never a finding. A sink that counts nothing drops it.
    outside: *const fn (*Sink, rules.Rule, u32) Error!void = countsNothing,
    /// A site of the rule at the offset in code no compiled root holds
    /// (`binding.Unknown.not_reached`): counted per rule apart from `outside`, never a finding.
    /// A sink that counts nothing drops it.
    not_reached: *const fn (*Sink, rules.Rule, u32) Error!void = countsNothing,
    /// A site at the offset of a declared ban that only reports, which glint does not resolve: counted per
    /// rule, where at gate it is a run error. A sink that counts nothing drops it.
    unread: *const fn (*Sink, rules.Rule, u32) Error!void = countsNothing,
    /// A site of a hygiene rule at the offset that the rule cannot decide (what it reads there
    /// does not resolve in code the run reached): no finding and no count, but a suppression of the rule on its line
    /// met a site and is not stale, its staleness judged only where a run decides the site. A
    /// sink that judges no suppression drops it.
    undecided: *const fn (*Sink, rules.Rule, u32) Error!void = countsNothing,

    fn suppressesNothing(_: *Sink, _: rules.Rule, _: u32) bool {
        return false;
    }
    fn countsNothing(_: *Sink, _: rules.Rule, _: u32) Error!void {}
};
/// Compiled rule. Metadata and callback are validated once before execution.
pub const Rule = struct { definition: rules.Definition, check: *const fn (*RuleContext) Error!void };
/// Checked immutable handle for all model queries.
pub fn source(self: *const RuleContext) Project.QueryError!Project.Handle {
    return self.project.handle(self.file);
}
/// Same-run declaration/type resolver. Unknown values carry their missing fact. With compiled
/// roots, a site in code none of them holds is not reached (`binding.Unknown.not_reached`): the
/// compiler established nothing there, and the source does not stand in for it. A syntactic
/// rule asks no such question, so it reads every file, reached or not.
pub fn resolve(self: *RuleContext, node: Project.NodeId) Error!Typed.Value {
    return self.resolveIn(self.file, try self.project.node(try self.source(), node));
}

/// `resolve`, of a node of `file`.
pub fn resolveIn(self: *RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!Typed.Value {
    if (!try self.reached(file, node)) return .{ .unknown = .not_reached };
    return self.typed().resolve(file, node);
}
/// What an `@import` node of `file` names: the run's mapping, read in every file, reached or
/// not. Which module or file a name maps to is the run's, not the compiler's answer at a site
/// (a file-scope `@import` is comptime-only, a node no compiled root holds).
pub fn imported(self: *RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!Typed.Value {
    return self.typed().resolve(file, node);
}
/// What the words at `node` of `file` name: the type a declaration writes (a function's result, a
/// parameter's), a callee's path. Read in every file, reached or not: they name the same whether or
/// not a compiled root holds the code around them.
pub fn spelled(self: *RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!Typed.Value {
    return self.typed().resolve(file, node);
}
/// Whether a node of `file` is in code a compiled root holds, or there are none (a plain run,
/// which reads every file as reached). Unknown reachability (no function or declaration holds
/// the node) is reached: the source answers, as it does without compiled roots.
fn reached(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    return self.typed().reached(file, node);
}

// The facts a rule reads, each through this context. A site query (what a node resolves to,
// names, casts to, holds, or fixes at compile time) answers not reached where no compiled root holds
// the node, as `resolve` does; a query of a declaration, a container or a file reads it as
// the run reads it, its site having been asked first.

/// The declaration a name or member access at `node` refers to (`Typed.definition`).
pub fn definition(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!binding.Named {
    if (!try self.reached(file, node)) return .{ .unknown = .not_reached };
    return self.typed().definition(file, node);
}
/// The declaration a reflective builtin at `node` names (`Typed.reflected`).
pub fn reflected(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!binding.Named {
    if (!try self.reached(file, node)) return .{ .unknown = .not_reached };
    return self.typed().reflected(file, node);
}
/// The declarations a literal's `name` may be, by the type its place gives it
/// (`Typed.literalDeclarations`).
pub fn literalDeclarations(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index, name: []const u8) Error!binding.Definitions {
    if (!try self.reached(file, node)) return .{ .unknown = .not_reached };
    return self.typed().literalDeclarations(file, node, name);
}
/// Whether a compiled instance of a type function's container holds its declaration `decl` as a
/// value (`Typed.realizedValue`).
pub fn realizedValue(self: *const RuleContext, decl: binding.Decl) Error!bool {
    return self.typed().realizedValue(decl);
}
/// The type a cast at `node` makes, by its place (`Typed.castType`).
pub fn castType(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!Typed.Value {
    if (!try self.reached(file, node)) return .{ .unknown = .not_reached };
    return self.typed().castType(file, node);
}
/// What a site is fixed to at compile time (`comptimeValue`).
pub const ComptimeValue = union(enum) {
    value: Typed.Comptime,
    /// Fixed by nothing the source writes there: only the compilation or the running program has it.
    open,
    /// Code no compiled root holds, with the value the source writes there, if any: by it a rule
    /// tells whether the site is one it looks for, to count it, never to decide it.
    not_reached: ?Typed.Comptime,
};
/// The compile-time value at `node` (`Typed.comptimeValue`).
pub fn comptimeValue(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!ComptimeValue {
    const written = try self.typed().comptimeValue(file, node);
    if (!try self.reached(file, node)) return .{ .not_reached = written };
    return if (written) |value| .{ .value = value } else .open;
}
/// The field name a builtin's argument spells (`Typed.fieldName`).
pub fn fieldName(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!Typed.FieldName {
    return self.typed().fieldName(file, node);
}
/// Whether `name` is a field of `holder`'s own type (`Typed.fieldNameOwn`).
pub fn fieldNameOwn(self: *const RuleContext, file: Project.FileId, holder: Ast.Node.Index, name: Ast.Node.Index) Error!bool {
    return self.typed().fieldNameOwn(file, holder, name);
}
/// Whether a field name may be `name` (`Typed.mayName`).
pub fn mayName(self: *const RuleContext, named: Typed.FieldName, name: []const u8) bool {
    return self.typed().mayName(named, name);
}
/// Whether the expression at `node` is a value, not a type (`Typed.isValue`).
pub fn isValue(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    return self.typed().isValue(file, node);
}
/// Whether `node` is in a branch no build compiles (`Typed.guardedOut`).
pub fn guardedOut(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    return self.typed().guardedOut(file, node);
}
/// Whether a compiled root holds code for the call at `node` itself (`Typed.callCompiled`).
pub fn callCompiled(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    return self.typed().callCompiled(file, node);
}
/// Whether the type written at `node` is `type` (`Typed.typeIsType`).
pub fn typeIsType(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    return self.typed().typeIsType(file, node);
}
/// Whether `node` names a `comptime` parameter (`Typed.comptimeParameter`).
pub fn comptimeParameter(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) bool {
    return self.typed().comptimeParameter(file, node);
}
/// The function whose body holds `node` (`Typed.functionHolding`).
pub fn functionHolding(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) ?binding.Decl {
    return self.typed().functionHolding(file, node);
}
/// The value a declaration gives (`Typed.declaration`).
pub fn declaration(self: *const RuleContext, decl: binding.Decl) Error!Typed.Value {
    return self.typed().declaration(decl);
}
/// The declaration an alias chain from `decl` ends at (`Typed.origin`).
pub fn origin(self: *const RuleContext, decl: binding.Decl) Error!binding.Named {
    return self.typed().origin(decl);
}
/// Every declaration an alias chain from `decl` may end at (`Typed.origins`).
pub fn origins(self: *const RuleContext, decl: binding.Decl) Error!binding.Definitions {
    return self.typed().origins(decl);
}
/// The value a function returns, as a template of its result (`Typed.template`).
pub fn template(self: *const RuleContext, decl: binding.Decl) Error!?Typed.Value {
    return self.typed().template(decl);
}
/// Whether a container holds another by value in its compiled members (`Typed.containerHolds`).
pub fn containerHolds(self: *const RuleContext, holder: Typed.Container, want: Typed.Container, stops: []const Typed.Container) Error!binding.Is {
    return self.typed().containerHolds(holder, want, stops);
}
/// What each member of a type a declaration builds holds of a container (`Typed.builtHolds`).
pub fn builtHolds(self: *const RuleContext, file: Project.FileId, scope: Model.Scope.Id, name: []const u8, want: Typed.Container, stops: []const Typed.Container) Error!?[]const binding.Is {
    return self.typed().builtHolds(file, scope, name, want, stops);
}
/// The expressions a function returns (`Typed.returnedValues`).
pub fn returnedValues(self: *const RuleContext, function: binding.Decl) Error!?[]const Ast.Node.Index {
    return self.typed().returnedValues(function);
}
/// The member `name` of a container (`Typed.member`).
pub fn member(self: *const RuleContext, container: Typed.Container, name: []const u8) ?binding.Decl {
    return self.typed().member(container, name);
}
/// A file's root container (`Typed.rootOf`).
pub fn rootOf(self: *const RuleContext, file: Project.FileId) Typed.Container {
    return self.typed().rootOf(file);
}
/// Whether a file is std's (`Typed.standard`).
pub fn standard(self: *const RuleContext, file: Project.FileId) Error!bool {
    return self.typed().standard(file);
}
/// Whether a file is the program's own (`Typed.program`).
pub fn program(self: *const RuleContext, file: Project.FileId) Error!bool {
    return self.typed().program(file);
}
/// Whether a scope is on the module's public surface (`Typed.onSurface`).
pub fn onSurface(self: *const RuleContext, file: Project.FileId, scope: Model.Scope.Id) Error!bool {
    return self.typed().onSurface(file, scope);
}
/// Whether a scope is exported on the surface (`Typed.exportedSurface`).
pub fn exportedSurface(self: *const RuleContext, file: Project.FileId, scope: Model.Scope.Id) Error!bool {
    return self.typed().exportedSurface(file, scope);
}
/// Whether a scope is on the surface through an alias (`Typed.aliasedOnSurface`).
pub fn aliasedOnSurface(self: *const RuleContext, file: Project.FileId, scope: Model.Scope.Id) Error!bool {
    return self.typed().aliasedOnSurface(file, scope);
}
/// The run's one `T`, kept across files (`Typed.memo`).
pub fn memo(self: *const RuleContext, comptime T: type) Error!*T {
    return self.typed().memo(T);
}
/// The run's allocator: what a `memo` holds is made on it (`keep`).
pub fn runAllocator(self: *const RuleContext) std.mem.Allocator {
    return self.typed().gpa;
}
/// The calls a file makes (`Typed.calls.in`).
pub fn callsIn(self: *const RuleContext, file: Project.FileId) Error![]const Typed.calls.Call {
    return Typed.calls.in(self.typed(), file);
}
/// The call at `node`, if one is there (`Typed.calls.at`).
pub fn callAt(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!?Typed.calls.Call {
    return Typed.calls.at(self.typed(), file, node);
}
/// The values an expression may hold (`Typed.accesses.valuesOf`).
pub fn valuesOf(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!syntax.Values {
    if (!try self.reached(file, node)) return .{ .unknown = .not_reached };
    return syntax.valuesOf(self.typed().gpa, &self.project.at(file).file.tree, &self.project.at(file).model, node);
}
/// The access path an expression spells (`Typed.accesses.pathOf`).
pub fn pathOf(self: *const RuleContext, file: Project.FileId, node: Ast.Node.Index) Error!Typed.Path {
    return self.typed().pathOf(file, node);
}
/// Whether two expressions are the same place (`Typed.accesses.samePlace`).
pub fn samePlace(self: *const RuleContext, file: Project.FileId, a: Ast.Node.Index, b: Ast.Node.Index) Error!binding.Is {
    return self.typed().samePlace(file, a, b);
}
/// The rules a package root declares (`PackageRules.of`).
pub fn packageRules(self: *const RuleContext, root: Project.FileId) Error!*const PackageRules.Rules {
    const run = self.typed();
    return PackageRules.of(run.gpa, self.project, try run.memo(PackageRules.Memo), root);
}
/// Where an entry of `lint_rules` read from the roots `from` stands under `rule`
/// (`PackageRules.rank`).
pub fn packageRank(self: *const RuleContext, from: []const Project.FileId, rule: rules.Definition) Error!?usize {
    const run = self.typed();
    return PackageRules.rank(run.gpa, self.project, try run.memo(PackageRules.Memo), from, rule);
}
/// Whether `decl`'s parameters, past the first `skip` (a method's receiver), can take the
/// arguments of `call` (written in the checked file), by what Zig allows: as many, none a
/// literal where a struct is taken (but an enum literal naming a declaration of it, `.default`),
/// and none a type where a value of a struct, a pointer or a number is taken (a type goes only to
/// a `type` or `anytype` parameter).
pub fn accepts(self: *RuleContext, decl: binding.Decl, call: Ast.full.Call, skip: usize) Error!bool {
    const target = &self.project.at(decl.file).file.tree;
    const tree = &self.project.at(self.file).file.tree;
    var buffer: [1]Ast.Node.Index = undefined;
    const function = target.fullFnProto(&buffer, self.project.at(decl.file).model.declarations[@backingInt(decl.index)].node) orelse return true;
    var it = function.iterate(target);
    var position: usize = 0;
    while (it.next()) |param| : (position += 1) {
        if (position < skip) continue;
        const index = position - skip;
        if (index >= call.ast.params.len) return false;
        const argument = call.ast.params[index];
        const written = param.type_expr orelse continue;
        const literal = switch (tree.nodeTag(argument)) {
            .enum_literal, .number_literal, .string_literal, .char_literal => true,
            else => false,
        };
        const given_type = !literal and try self.isType(argument);
        if (!literal and !given_type) continue;
        const kind = try self.typed().resolve(decl.file, written);
        // A type given where the parameter takes a value: turned away only where every build's
        // parameter type does.
        if (given_type) {
            var rejects: Typed.Join = .{};
            for (Typed.valueParts(&kind)) |part| rejects.add(part, switch (part) {
                .container, .pointer, .optional => true,
                .primitive => |name| !std.mem.eql(u8, name, "type"),
                .alternatives => null, // a choice, never a part (valueParts): not known
                else => false,
            });
            if (rejects.all() == true) return false;
        }
        if (literal and kind == .container) {
            const scope_node = self.project.at(kind.container.file).model.scopes[@backingInt(kind.container.scope)].node;
            const owner = &self.project.at(kind.container.file).file.tree;
            if (scope_node == .root or owner.tokenTag(owner.nodeMainToken(scope_node)) == .keyword_struct) {
                if (tree.nodeTag(argument) != .enum_literal) return false;
                const name = try binding.memberName(self.allocator, tree.tokenSlice(tree.nodeMainToken(argument)));
                const named = self.member(kind.container, name) orelse return false;
                if (self.project.at(named.file).model.declarations[@backingInt(named.index)].kind == .field) return false;
            }
        }
    }
    return position - @min(position, skip) == call.ast.params.len;
}
/// Whether `node`, in the checked file, is a type: written as one (a pointer, array, optional or
/// error union type, a container), naming one, made by a call to a function that returns
/// `type`, or given by a builtin that makes types.
fn isType(self: *RuleContext, node: Ast.Node.Index) Error!bool {
    const tree = &self.project.at(self.file).file.tree;
    if (tree.fullPtrType(node) != null or tree.fullArrayType(node) != null) return true;
    var buffer: [2]Ast.Node.Index = undefined;
    if (tree.fullContainerDecl(&buffer, node) != null) return true;
    var call_buffer: [1]Ast.Node.Index = undefined;
    if (tree.fullCall(&call_buffer, node)) |call| {
        // A callee that does not resolve may make anything: its call is no type shown, so it
        // turns no candidate away (`accepts` rejects only on a type it sees given).
        const decl = switch (try self.typed().definition(self.file, call.ast.fn_expr)) {
            .decl => |found| found,
            .none, .unknown => return false,
        };
        const function = switch (try self.typed().origin(decl)) {
            .decl => |found| found,
            .none, .unknown => return false,
        };
        const record = self.project.at(function.file).model.declarations[@backingInt(function.index)];
        if (record.kind != .function) return false;
        const written = &self.project.at(function.file).file.tree;
        var proto_buffer: [1]Ast.Node.Index = undefined;
        const proto = written.fullFnProto(&proto_buffer, record.node) orelse return false;
        const result = proto.ast.return_type.unwrap() orelse return false;
        return written.nodeTag(result) == .identifier and std.mem.eql(u8, written.tokenSlice(written.nodeMainToken(result)), "type");
    }
    switch (tree.nodeTag(node)) {
        .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => {
            const name = tree.tokenSlice(tree.nodeMainToken(node));
            for ([_][]const u8{ "@TypeOf", "@Vector", "@FieldType", "@Struct", "@Union", "@Tuple", "@Enum", "@EnumLiteral", "@Int", "@Pointer", "@Fn", "@This" }) |made| if (std.mem.eql(u8, name, made)) return true;
            return false;
        },
        .optional_type, .error_union => return true,
        // A type in every build's reading of the name.
        .identifier, .field_access => {
            const value = try self.typed().resolve(self.file, node);
            const named = value == .primitive and try self.namesPrimitive(node);
            var each: Typed.Join = .{};
            for (Typed.valueParts(&value)) |part| each.add(part, switch (part) {
                .container => true,
                .primitive => named,
                .alternatives => null, // a choice, never a part (valueParts): not known
                else => false,
            });
            return each.all() == true;
        },
        else => return false,
    }
}
/// Whether a name in the checked file names a type of the language's (`u8`, or a `const` that is
/// one), where `Typed.Value.primitive` is as well a value of it (`true`, a `u8` parameter).
fn namesPrimitive(self: *RuleContext, node: Ast.Node.Index) Error!bool {
    var file = self.file;
    var name = syntax.ungrouped(&self.project.at(file).file.tree, node);
    switch (try self.typed().definition(file, name)) {
        .none => {},
        .unknown => return false,
        .decl => |decl| {
            const end = switch (try self.typed().origin(decl)) {
                .decl => |found| found,
                .none, .unknown => decl,
            };
            const record = self.project.at(end.file).model.declarations[@backingInt(end.index)];
            const tree = &self.project.at(end.file).file.tree;
            if (record.kind != .variable) return false;
            const variable = tree.fullVarDecl(record.node) orelse return false;
            if (tree.tokenTag(variable.ast.mut_token) != .keyword_const) return false;
            file = end.file;
            name = syntax.ungrouped(tree, variable.ast.init_node.unwrap() orelse return false);
            if (tree.nodeTag(name) != .identifier or try self.typed().definition(file, name) != .none) return false;
        },
    }
    const tree = &self.project.at(file).file.tree;
    if (tree.nodeTag(name) != .identifier) return false;
    const spelling = tree.tokenSlice(tree.nodeMainToken(name));
    for ([_][]const u8{ "true", "false", "null", "undefined" }) |value| if (std.mem.eql(u8, spelling, value)) return false;
    return std.zig.primitives.isPrimitive(spelling);
}
/// Reports one site; common runner supplies ordering, metadata and reason suppression.
pub fn emit(self: *RuleContext, rule: rules.Rule, start: u32, end: u32, message: []const u8) Error!void {
    return self.emitRelated(rule, start, end, message, &.{});
}
pub fn emitRelated(self: *RuleContext, rule: rules.Rule, start: u32, end: u32, message: []const u8, related: []const Report.Span) Error!void {
    return self.emitFixed(rule, start, end, message, related, &.{});
}
/// Reports one site with its deterministic fix: edits of the checked file's bytes.
pub fn emitFixed(self: *RuleContext, rule: rules.Rule, start: u32, end: u32, message: []const u8, related: []const Report.Span, fix: []const Report.Edit) Error!void {
    if (!self.config.has(rule)) return;
    if (rules.definition(rule, self.definitions) == null) return error.InvalidSelection;
    const bytes = try self.project.source(try self.source());
    if (start > end or end > bytes.len) return error.InvalidHandle;
    for (related) |span| {
        const target = self.project.handle(span.file);
        if (span.start > span.end or span.end > (try self.project.source(target)).len) return error.InvalidHandle;
    }
    for (fix) |e| if (e.start > e.end or e.end > bytes.len) return error.InvalidHandle;
    if (self.declarationData(start)) return;
    // Rules may retain no temporary message storage in the report: the sink copies it.
    return self.sink.diagnostic(self.sink, rule, start, end, message, related, fix);
}
/// A site at `token` with its deterministic fix.
pub fn fixedAt(self: *RuleContext, rule: rules.Rule, token: std.zig.Ast.TokenIndex, message: []const u8, fix: []const Report.Edit) Error!void {
    const tree = try self.project.syntax(try self.source());
    if (token >= tree.tokens.len) return error.InvalidHandle;
    const span = tree.tokenToSpan(token);
    try self.emitFixed(rule, span.start, span.end, message, &.{}, fix);
}
pub fn at(self: *RuleContext, rule: rules.Rule, token: std.zig.Ast.TokenIndex, message: []const u8) Error!void {
    const tree = try self.project.syntax(try self.source());
    if (token >= tree.tokens.len) return error.InvalidHandle;
    const span = tree.tokenToSpan(token);
    try self.emit(rule, span.start, span.end, message);
}
/// Whether a finding of `rule` at `token` would be suppressed (`Sink.suppresses`), the
/// suppression left unused.
pub fn suppressedAt(self: *RuleContext, rule: rules.Rule, token: std.zig.Ast.TokenIndex) Error!bool {
    const tree = try self.project.syntax(try self.source());
    if (token >= tree.tokens.len) return error.InvalidHandle;
    return self.sink.suppresses(self.sink, rule, tree.tokenStart(token));
}
/// Stops the run: what the configuration asks of the checked file names nothing in it (a stale
/// function-length exception, a disallowed declaration that does not resolve). A site is a
/// finding or nothing; a configuration that cannot be read is neither.
pub fn refuse(self: *RuleContext, why: []const u8) Error!void {
    return self.sink.refuse(self.sink, why);
}
/// A ban's site where a fact it reads is unknown (`why`), never a pass and never a finding. Where
/// the unknown is glint's own failure the run is incomplete: a run error names the rule, the
/// place and the reason, so the gate fails by name; under a declared ban that only reports the site is
/// counted (`onlyReports`). Where it is outside the ban's language (a
/// generic position, `binding.Unknown.meaning`) the site is counted for the rule in the report, and
/// a site in code no compiled root holds is counted apart, as not reached. A hygiene
/// rule's is `undecidedAt`.
pub fn unknownAt(self: *RuleContext, rule: rules.Rule, token: Ast.TokenIndex, why: binding.Unknown) Error!void {
    const tree = try self.project.syntax(try self.source());
    if (token >= tree.tokens.len) return error.InvalidHandle;
    const start = tree.tokenStart(token);
    if (self.declarationData(start)) return;
    if (why == .not_reached) return self.sink.not_reached(self.sink, rule, start);
    switch (why.meaning()) {
        .outside => return self.sink.outside(self.sink, rule, start),
        .failure => {
            if (self.onlyReports(rule)) return self.sink.unread(self.sink, rule, start);
            const location = tree.tokenLocation(0, token);
            const named = (rules.definition(rule, self.definitions) orelse return error.InvalidSelection).name;
            try self.refuse(try self.allocator.print("{d}:{d}: {s} cannot read `{s}`: glint does not resolve what it reads there ({t}), so it can neither report nor pass the site", .{ location.line + 1, location.column + 1, named, tree.tokenSlice(token), why }));
        },
    }
}
/// Whether `rule` is one a package declares that the checked file is not held to at gate: what glint cannot
/// read of it there is counted, never a run error, as its findings fail nothing either.
pub fn onlyReports(self: *const RuleContext, rule: rules.Rule) bool {
    const known = rules.definition(rule, self.definitions) orelse return false;
    return known.declared != null and self.config.level(rule) != .gate;
}
/// A site of a hygiene rule at `token` that the rule cannot decide, and why: never a finding, as
/// hygiene reports only what it knows. One in code no compiled root holds (every site that needs a
/// type, in a run without roots) is counted not reached, as a ban's is, so a run that could not
/// look never reads as one that found nothing; any other is silent, but a suppression of the rule
/// on its line met it (`Sink.undecided`).
pub fn undecidedAt(self: *RuleContext, rule: rules.Rule, token: Ast.TokenIndex, why: binding.Unknown) Error!void {
    const tree = try self.project.syntax(try self.source());
    if (token >= tree.tokens.len) return error.InvalidHandle;
    if (self.declarationData(tree.tokenStart(token))) return;
    if (why == .not_reached) return self.sink.not_reached(self.sink, rule, tree.tokenStart(token));
    return self.sink.undecided(self.sink, rule, tree.tokenStart(token));
}
/// Whether byte `start` of the checked file lies in the initializer of its `lint_rules`: the
/// package's declaration, data glint reads (PackageRules), never a use. A table naming what its
/// rule replaces (`.decl = std.posix.read`) or a governed type names it, so no rule reports a
/// site there; what glint cannot read of the table is the table's own problem
/// (`Runner.declarationProblems`).
fn declarationData(self: *const RuleContext, start: u32) bool {
    const decl = binding.member(self.project, binding.rootOf(self.project, self.file), "lint_rules") orelse return false;
    const held = self.project.at(self.file);
    const declared = held.model.declarations[@backingInt(decl.index)];
    if (declared.kind != .variable) return false;
    const tree = &held.file.tree;
    const init = (tree.fullVarDecl(declared.node) orelse return false).ast.init_node.unwrap() orelse return false;
    const last = tree.lastToken(init);
    return start >= tree.tokenStart(tree.firstToken(init)) and start < tree.tokenStart(last) + tree.tokenSlice(last).len;
}
/// Whether a token is test code: inside a `test` block or the branch of an `if` only a test build
/// takes (`builtin.is_test`), or in an input the caller classifies as a test or the
/// configuration's `test_inputs` names, whoever runs glint. Nothing else is: a file
/// only tests import, a private function only tests call and a fuzz target outside a `test` block
/// are production code. The one answer for every rule that exempts test code.
pub fn inTest(self: *const RuleContext, token: std.zig.Ast.TokenIndex) bool {
    const held = self.project.at(self.file);
    if (self.test_input) return true;
    return inTestScope(held, token);
}
/// Whether a token of `held` is test code: a test input, or in a scope of tests (`inTest`).
fn inTestScope(held: *const Project.Source, token: Ast.TokenIndex) bool {
    if (held.input.classification == .@"test") return true;
    var scope: ?Model.Scope.Id = held.model.scopeOf(token);
    while (scope) |id| {
        const each = &held.model.scopes[@backingInt(id)];
        if (each.kind == .@"test") return true;
        scope = each.parent;
    }
    return false;
}
pub fn selected(self: *const RuleContext, selection: []const rules.Rule) bool {
    for (selection) |rule| if (self.config.has(rule)) return true;
    return false;
}
/// A token of a file, as a finding's related place.
pub fn spanOf(self: *const RuleContext, file: Project.FileId, token: std.zig.Ast.TokenIndex) Report.Span {
    const held = self.project.at(file).file;
    const named = held.tree.tokenToSpan(token);
    const line = held.line(named.start);
    return .{ .file = file, .start = named.start, .end = named.end, .line = line + 1, .column = held.column(named.start) };
}
pub fn atDefinition(self: *RuleContext, rule: rules.Rule, token: std.zig.Ast.TokenIndex, message: []const u8, target: binding.Decl) Error!void {
    return self.atDefinitionFixed(rule, token, message, target, &.{});
}
/// A site at `token` naming `target`, with its deterministic fix.
pub fn atDefinitionFixed(self: *RuleContext, rule: rules.Rule, token: std.zig.Ast.TokenIndex, message: []const u8, target: binding.Decl, fix: []const Report.Edit) Error!void {
    const named = self.project.at(target.file).model.declarations[@backingInt(target.index)].token;
    const related = [_]Report.Span{self.spanOf(target.file, named)};
    const site_tree = try self.project.syntax(try self.source());
    const site = site_tree.tokenToSpan(token);
    try self.emitFixed(rule, site.start, site.end, message, &related, fix);
}

test "a rule reaches the run's types only through the context: no field or method hands them out" {
    // A rule writing `c.typed.resolve(...)` does not compile: the context holds only the
    // door, which carries nothing a rule reads, and nothing public of it gives the reader back.
    try std.testing.expectEqual(@as(usize, 1), @typeInfo(Typed.Door).@"struct".field_names.len);
    inline for (@typeInfo(RuleContext).@"struct".field_types) |field| {
        try std.testing.expect(!handsTyped(field));
    }
    inline for (@typeInfo(RuleContext).@"struct".decl_names) |name| {
        const T = @TypeOf(@field(RuleContext, name));
        if (@typeInfo(T) == .@"fn") {
            if (@typeInfo(T).@"fn".return_type) |returned| try std.testing.expect(!handsTyped(returned));
        }
    }
}
test "every rule reads the compilation's types alone: a run's types default to compiled, and no runner sets them" {
    const run: Typed = .{ .project = undefined, .gpa = std.testing.allocator };
    try std.testing.expectEqual(Typed.Types.compiled, run.types);
    // The runner makes every run a rule's context holds (`hold`, which refuses any other).
    const runner = @embedFile("Runner.zig");
    try std.testing.expectEqual(@as(?usize, null), std.mem.find(u8, runner, "compiled_or_written"));
    try std.testing.expectEqual(@as(?usize, null), std.mem.find(u8, runner, ".types ="));
}
/// Whether a type is, or wraps in an error union or optional, a pointer to the run's reader.
fn handsTyped(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => |p| p.child == Typed,
        .optional => |o| handsTyped(o.child),
        .error_union => |e| handsTyped(e.payload),
        else => false,
    };
}
