//! Zig std front-end model and code rules. Runtime closure: aegis and std.
/// The version of glint, as its manifest names it.
pub const version: []const u8 = @import("release").version;
/// An owned, immutable project constructed from explicit source inputs.
pub const Project = @import("Project.zig");
/// Every way Zig moves a value: each ZIR instruction and Ast node form in one row of the
/// soundness matrix, or moving none.
pub const Constructs = @import("Constructs.zig");
/// Verifies CLI completion independently of finding acceptance.
pub const Completion = @import("Completion.zig");
/// Stable diagnostic selection IDs.
pub const Rule = @import("Rule.zig").Rule;
/// Explicit rule selection and work budgets.
pub const Config = @import("Rule.zig").Config;
/// A package's lint, from its `glint.json` and its `build.zig.zon`: what is linted, how each rule
/// weighs and what each file is held to. The command line, a gate and an editor read one.
pub const Policy = @import("Policy.zig");
/// A package's known findings, which fail nothing and only leave: the file of them, for a gate that reads
/// it and gives its entries to the run (`Runner.Options.known`).
pub const Known = @import("Known.zig");
/// The files of a package's lint, found on disk: the command line given a directory and a gate take
/// them from here, so that both check the same.
pub const PackageFiles = @import("PackageFiles.zig");
/// What a `build.zig.zon` says of its package.
pub const Package = @import("Package.zig");
/// Owned diagnostics and coverage, rendered as text, JSON or SARIF.
pub const Report = @import("Report.zig");
/// Runs the selected code checks over one frozen project, as its `RunOptions` say.
pub const run = @import("Runner.zig").run;
/// What a run checks: the rules and levels, compiled project rules, per-file settings, the `Io`.
pub const RunOptions = @import("Runner.zig").Options;
/// A run in its three parts, for a caller that holds one system's compiled roots at a time as the
/// command line does: `begin`, `judge` once for each system in `inOrder`'s order, loading its
/// roots before and letting them go after, then `finish`; `deinit` last. `run` is these over roots
/// all held at once.
pub const Runner = @import("Runner.zig");
/// What a compiled root established (`RunOptions.compiled`), loaded from its binary with
/// `Compiled.load`: the one way glint's `--compiled` and a host running glint as a library
/// read one.
pub const Compiled = @import("Compiled.zig");
/// Gives each line a compiled root states the one a project's sources have now, before a run over
/// that project reads the root. Only a build of Zig's incremental linker states others, as it
/// leaves the line of what only moved: such a root answers nothing of a project it does not follow.
pub const follow = @import("compiled/Lines.zig").follow;
/// A run's fixes applied: each file's bytes after them; and `Fix.edit`, any edits of a file's
/// bytes made as a fix's are.
pub const Fix = @import("Fix.zig");
/// The forms the release glint is built with took out of the language, rewritten over the
/// tokens: Z003's fix, and `Dropped.repair` for a caller that must compile a file before glint
/// reads it.
pub const Dropped = @import("Dropped.zig");
/// The word a suppression opens with: `// <suppression_keyword>: <rule>, ... -- <reason>`, on its
/// site's line or the line before.
pub const suppression_keyword = @import("Suppression.zig").keyword;
test {
    _ = @import("File.zig");
    _ = @import("Model.zig");
    _ = @import("binding.zig");
    _ = Project;
    _ = Completion;
    _ = Constructs;
    _ = @import("Rule.zig");
    _ = @import("Places.zig");
    _ = Policy;
    _ = Package;
    _ = @import("manifest.zig");
    _ = @import("Policy_test.zig");
    _ = @import("Migrations.zig");
    _ = @import("RuleTexts.zig");
    _ = @import("Excerpt.zig");
    _ = PackageFiles;
    _ = Known;
    _ = @import("ZigLibrary.zig");
    _ = @import("Suppression.zig");
    _ = @import("Runner.zig");
    _ = @import("Replaced.zig");
    _ = @import("Governed.zig");
    _ = RuleContext;
    _ = Fix;
    _ = Dropped;
    _ = @import("Typed.zig");
    _ = @import("syntax.zig");
    _ = @import("Compiled.zig");
    _ = @import("compiled/Answers.zig");
    _ = @import("compiled/Lines.zig");
    _ = @import("compiled/zig-0.17/Dwarf.zig");
    _ = @import("PackageRules.zig");
    _ = @import("Unchecked.zig");
    _ = @import("fuzz_test.zig");
    _ = @import("one_rule_test.zig");
    _ = cli;
}

/// Public compiled-rule context, shared with built-ins.
pub const RuleContext = @import("RuleContext.zig");
/// Compiled project rule descriptor.
pub const ProjectRule = RuleContext.Rule;
/// Whether something is so: yes, no, or unknown and why.
pub const Is = @import("Governed.zig").Is;
/// Whether a call calls std's declaration at a path (`mem.eql`), read by what its callee
/// resolves to: yes where every function it may call is that one, no where none is.
pub const stdCall = @import("Governed.zig").stdCall;
/// Rule metadata for custom IDs, versions and bug/policy classes.
pub const RuleDefinition = @import("Rule.zig").Definition;
/// The rules the project's packages declare in their `lint_rules`, each with the id this run gives
/// it: what a caller resolves a package rule's name against before it configures a run.
pub const packageRules = @import("Runner.zig").packageRules;
/// One rule id a project declares twice, and the files that declare it (`packageClash`).
pub const RuleClash = @import("PackageRules.zig").Clash;
/// The rule id the project's packages declare twice, and the files that declare it: why
/// `packageRules` and a run refuse such a project with `InvalidSelection`.
pub const packageClash = @import("Runner.zig").packageClash;
/// Explicit source overrides: callers select these using their own path dialect.
pub const FileConfig = @import("Runner.zig").FileConfig;

/// Parses a built-in or registered compiled-rule selection without numeric aliases.
pub const parseRule = @import("Rule.zig").parseConfigured;
/// Whether two paths are one with `/` or a Windows `\` between their parts, on every host alike:
/// how glint compares a file's name against what names it.
pub const samePath = @import("Rule.zig").samePath;

/// What the source binds by its spelling alone, with no types, no compile and no rule run: the
/// declaration an identifier or a member access names (`definition`), the one an alias leads to
/// (`origin`), and a namespace's members. A language server's definition and references read it.
pub const binding = struct {
    const bound = @import("binding.zig");
    pub const Decl = bound.Decl;
    pub const Namespace = bound.Namespace;
    pub const Bound = bound.Bound;
    pub const Named = bound.Named;
    pub const Unknown = bound.Unknown;
    pub const Error = bound.Error;
    pub const definition = bound.definition;
    pub const origin = bound.origin;
    pub const member = bound.member;
    pub const rootOf = bound.rootOf;
};
/// A member of a value (`self.update`), which binding leaves to types: by the type the
/// compilation gives it, or, made with `.types = .compiled_or_written`, by the container type its
/// source writes where none is compiled yet (`definitionSourced` says which). A language
/// server's reader; no rule reads written types (`RuleContext.hold` refuses them).
pub const Typed = @import("Typed.zig");
/// What an expression or a type is, as far as glint can say: `Typed`'s answer to a project rule.
pub const Value = @import("Typed.zig").Value;
/// A name a file declares (a variable, a function, a parameter, a capture or a field), with the
/// scope that holds it and how many references in the file name it.
pub const Declaration = @import("Model.zig").Declaration;
/// A part of a file that holds names of its own (the file, a container, a function, a block), its
/// first and last token, and the scope around it.
pub const Scope = @import("Model.zig").Scope;
/// A use of a name in a file, and the declaration of that file it names by scope alone, or why
/// none is known.
pub const Reference = @import("Model.zig").Reference;

/// The filesystem command-line driver a project's own linter calls with its compiled rules.
pub const cli = @import("cli.zig");
