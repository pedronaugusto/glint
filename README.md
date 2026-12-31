# glint

glint is a linter for Zig. It reads source with Zig's own parser and lowering, resolves what each reference
names, takes every type from the compiler itself (the DWARF of the package's compiled roots), and reports two
kinds of rule:
- a **ban**: a construct is not used outside a declared seam, and every site is a finding;
- **hygiene**: dead code, unused imports, naming, length, deprecations, reported only where glint is certain.

A run ends in findings, reports, or a run error that says what glint could not read and how to fix it. There
is no "undecided" result, and glint does not prove a program safe. A site in code no compiled root holds is
counted as not reached, by rule, and never decided. A package can declare its own rules: aegis does, so code
whose module imports aegis is checked against going around it.

## Install

Requires Zig 0.17.1. Fetch with `zig fetch --save git+https://github.com/pedronaugusto/glint`. To use it as a
library, take the `glint` module through `b.dependency`. To run the command line:

```sh
git clone https://github.com/pedronaugusto/glint.git
cd glint
zig build -Doptimize=safe
./zig-out/bin/glint src/main.zig
```

## Stability

glint is 0.x and tracks Zig 0.17.x. A breaking change comes only in a minor release (0.8 to 0.9), with a
CHANGELOG entry saying what changed and what to write instead; a patch release never breaks. A configuration
or a command line naming a rule glint does not have is refused by name.

## Usage

```sh
glint .                                     # the package here: the files its lint checks
glint src/net                               # those of them below a directory
glint src/main.zig src/other.zig            # files, held to the glint.json of their package
glint --reviewed src/main.zig               # every rule not off by default, reported
glint . --write-known                       # list what fails now as known (docs/design.md), once
glint --only Z026 --only D001 src/main.zig  # just these rules, at gate
glint --config other.json --files-from list.txt
glint --format line src/main.zig            # text, line (one a finding, for editors and logs), json or sarif
glint --compiled zig-out/compiled-roots/0-tests.o src/main.zig   # types from a compiled root
glint --rules                               # every rule, at the level this package gives it
glint --explain Z026                        # what a rule claims, reads and leaves
```

A path is a package's directory, a directory in it or a file, and `--files-from` names a newline-separated list of
files. The rules are those of the package's `glint.json` and `build.zig.zon`, or the profile `standard` with no
`glint.json`. A run on a directory needs no option, and runs no build: it leaves out each module only the build
maps and names it, with the rules such a module may declare, so it is a quick look at a package and not its
lint. Wire the lint into the build for that. Relative imports are followed within
the input directories. `--module NAME=FILE` maps a named module, `--package NAME=DIR` names the package a
directory holds, and `--zig-lib-path DIR` finds std, which is otherwise the library of the `zig` on the path. An
import no mapping names is, in a run on files, a run error that says how to map it. `glint --help` lists every option, and `glint --man` writes them as a manual page:

```sh
glint --man > glint.1 && man ./glint.1      # or into a man path: ~/.local/share/man/man1/glint.1
glint --completions zsh > ~/.zfunc/_glint   # bash, zsh, fish or powershell
```

Types come from compiled roots, `--compiled BINARY` (repeated): an object the package's build compiled for
x86_64, on any system, with Zig's self-hosted backend (`-ofmt=elf -fno-llvm -fno-lld`), whose DWARF gives each
local's and parameter's type and says which functions were compiled. A rule that needs a site's type, a ban or
hygiene, counts it as not reached where no root holds the function. A run without roots decides no typed
site, and its report says how many each rule left. A package makes them in its build.zig, a root for each test and
each program:

```zig
_ = @import("glint").addCompiledRoots(b, &.{.{ .name = "tests", .module = tests.root_module }});
```

`zig build compiled-roots -Dtarget=x86_64-linux` then installs `zig-out/compiled-roots/0-tests.o`. Code for
another system is typed by that system's roots, given in the same run: `-Dtarget=x86_64-windows -Dofmt=elf --prefix
windows` installs Windows's under `windows/compiled-roots`. Name each root's system (`--compiled linux=BINARY
--compiled windows=BINARY`) and each system is judged by its own: a finding that does not hold on all of them says
where it does, as `(on windows)`. glint holds one system's roots in memory at a time. preflight's lint
collects a package's roots by itself: every test, every module the package exports and every artifact it builds,
each public container reached, and its build scripts. Code for a system no root given is built for, or for another
architecture, and a generic function nothing instantiates are in no root: their sites are not reached, as they are
not for the compiler.

A package's `glint.json` names a profile (`standard` where it names none), sets single rules over it, and
holds the seams, limits, vendored files and test paths; [docs/design.md](docs/design.md) lists its keys. The
`build.zig.zon` beside it says what the package ships, which P007, P008, P009 and the rules packages declare
hold; with none, every file given is held to them, and the run says so. `glint.Policy` reads both for a program
that runs glint itself.

Exit 0 means a completed run with no finding at gate, 1 a finding at gate, and 2 a run error or a failure
(arguments, configuration, input, output, tool or cancellation). A finding that only reports is printed with
`(report)` after it and fails nothing.

A single site is answered by one comment that gives its reason, naming one rule or several:

```zig
// glint-ignore: Z026 -- the cache is advisory; a failed write leaves the old entry
cache.store(key, value) catch {};
```

A whole file or directory is answered by a seam in the project's configuration (the path or pattern, its rules, a
reason), and `test_inputs` names the inputs read as test code. Every suppression and every seam is counted in
the report. `glint --fix` (preflight's `zig build fix`) writes the fix a finding carries: a deprecated name's
current one (Z011), a form Zig dropped (Z003), missing parentheses (Z034), `expectEqual` for a compared `expect`
(Z040), and the answer a package's rule names as a drop-in. It also drops from a suppression each rule that met no
site under it.

## Design

[docs/design.md](docs/design.md) holds every rule's claim and its closed list of constructs, the package
vocabulary, the configuration, run errors, and what glint does not claim.

## Scope

- **Bans**: discarded errors (Z026), project-declared bans (P006), operations Zig leaves unchecked (P007:
  unsafe builtins and casts, `extern`, `asm`, many-item pointer arithmetic, `std.c`, `std.os.linux`,
  `std.os.windows`, the import of an external module: translate-c's C, a Run step's output), and every rule a
  package declares as a ban (aegis's A001, A007, A008, A009, A011, A013, A015, and A012 and A021 where
  selected). Those on what the package replaces only report, a line each, until a project asks for them:
  `{"id": "aegis", "level": "gate"}` in `rules`, or the profile `strict`. Off by default: an unwrap that can trap (P010), `undefined` outside a test (P011), leftover
  debugging (P012).
- **Hygiene**: naming, syntax the next Zig refuses (Z003, Z034), line and function length, deprecated calls,
  private types in public signatures, unused imports, dead declarations, an assertion of `a and b`, debug
  prints, identifying integers of one type that may stand for one another (P008), a pointer into the frame
  returned (P009), a call handed the place a compound assignment updates (Z057), a read of a file opened
  write-only (Z058), a directory iterated that was opened without `.iterate` (Z059), a descriptor duplicated
  onto a number the source fixes (Z060), standard output or error written through a positional writer (P014),
  four spellings with a shorter one that says the same (Z062-Z065), a private function that never returns the
  error it says it may (Z067), an `else` over an enum of the package's own (Z068), a literal that reads the
  place it is assigned to after changing it (Z069), five styles a project may choose, off until it names
  them (imports and fields in order, code and tasks left in comments, public functions with an inferred
  error set: Z070-Z074), and the rules Z035-Z056 (same operands, constant
  conditions, narrow arithmetic widened, large stack arrays, NaN and inexact float comparisons, and more). At
  gate in `standard` and `strict` among them: Z044, Z049, Z052, Z053, Z058, Z059 and P014. Z069 is reported in
  `standard` and at gate in `strict`.
- **Not in scope**: proving that a program cannot panic, tracking input or overflow, or the lifetime of a
  pointer. Those belong to ReleaseSafe, to aegis's types, and to each package's fuzzing and testing allocator.
  glint itself never runs the checked project's build or its comptime code: the compiled roots it reads are
  built by its caller.

MIT. See [LICENSE](LICENSE).
