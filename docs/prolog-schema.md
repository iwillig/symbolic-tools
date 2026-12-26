# Reference: The Prolog Fact Schema

Every other doc in this project explains *how* one extractor works, or
walks through *one* worked example. This one is different: it's the
complete data dictionary — every fact predicate `symbolic parse` can
produce, across every supported language, in one place. If you're
writing a query and need to know exactly what a predicate's arguments
mean, or what's deliberately *not* captured, start here.

For how these facts are stored and cached (not what they mean), see
[`prolog-store.md`](prolog-store.md). For worked examples of *using*
these facts, see [`agent-examples.md`](agent-examples.md) and
[`lint-queries.md`](lint-queries.md).

## At a glance

| Predicate | Produced by | Meaning |
|---|---|---|
| `defines/5` | Erlang, TypeScript, Bash, Rust, Ruby, Python | A named function/definition exists |
| `function_decl/7` | Erlang, TypeScript, Rust | Normalized syntax-level function declaration/clause with parse-local identity and language kind |
| `export/4` | Erlang | A function an `-export` list makes callable from outside the file |
| `calls/5` | Erlang, TypeScript, Bash, Rust, Ruby, Python | A call site, shape varies per language |
| `py_definition/9` | Python | Named definition with file-scoped source identity and lexical qualified name |
| `py_call_site/11` | Python | Source-written call site with optional lexical caller, not a resolved call edge |
| `comment/3` | Erlang, TypeScript, Bash, Clojure, Ruby, Python | Every comment, unconditionally |
| `doc/5` | Erlang, TypeScript, Bash | A comment run immediately preceding a definition |
| `doc_tag/8` | TypeScript | One structured `@`-tag from inside a `doc/5` comment |
| `branch/5` | Erlang, TypeScript, Bash | A decision point inside a definition, for real complexity |
| `expr/6` | Erlang, TypeScript | A binary/unary expression, or a call site — keyed on real node identity |
| `expr_operator/2` | Erlang, TypeScript | That expression's operator, or (for a call) its `calls/5`-shaped `CallSpec` |
| `expr_operand/3` | Erlang, TypeScript | One operand's role/argument-index and which node fills it |
| `literal/7` | Erlang, TypeScript | A literal value used as an operand or passed as a call argument |
| `expr_ref/6` | Erlang, TypeScript | A bare identifier used as an operand or passed as a call argument |
| `object_key/5` | TypeScript | A property name on an object-literal pair |
| `return_object_key/6` | TypeScript | An object key structurally inside a valued return expression, with both source lines |
| `scope/4` | TypeScript | A function/block/module scope exists |
| `var_decl/6` | TypeScript | A variable/parameter is declared |
| `var_ref/6` | TypeScript | A variable is read and/or written |
| `resolves_to/2` | TypeScript | Which declaration a reference actually binds to |
| `var_decl_initialized/1` | TypeScript | That declaration has a "value" (an initializer) |
| `bare_new/5` | TypeScript | A `new X()` whose constructed value is discarded outright |
| `import_decl/4` | TypeScript | An `import` statement's raw module path |
| `export_decl/4` | TypeScript | A name a file makes public, and how |
| `stmt_block/6` | TypeScript | A `{}` block, `switch_case`, or `switch_default` exists |
| `stmt/6` | TypeScript | One direct statement inside a `stmt_block/6`, with its position |
| `last_switch_case/1` | TypeScript | That `switch_case`/`switch_default` has no case/default after it |
| `braceless_body/5` | TypeScript | An `if`/`else`/`for`/`while` whose body is a single bare statement |
| `return_stmt/5` | TypeScript | A `return`, and whether it specifies a value |
| `ts_syntax_type/8` | TypeScript | Source-written type syntax and byte span; does not imply type checking |
| `ts_analysis/4` | Parse pipeline | Type-analysis status for the scan scope |
| `ts_project/7` | TypeScript project checker | Selected tsconfig, compiler/options provenance, and project status |
| `ts_symbol/4` | TypeScript project checker | Checker-resolved symbol identity, name, and bounded kind |
| `ts_declaration/6` | TypeScript project checker | Symbol declaration location and byte span |
| `ts_declared_type/3` | TypeScript project checker | Checker type linked to a declaration |
| `ts_type_node/4` | TypeScript project checker | Bounded type graph node and display text |
| `ts_type_edge/4` | TypeScript project checker | Relationship between type graph nodes |
| `ts_type_at/7` | TypeScript project checker | Checker type at a source location and byte span |
| `ts_location_symbol/4` | TypeScript project checker | A checker-resolved symbol at a typed location |
| `ts_diagnostic/7` | TypeScript project checker | Compiler diagnostic, category, message, and source location when available |
| `heading/4` | Markdown | An ATX (`#`) heading |
| `code_block/3` | Markdown | A fenced code block and its declared language |
| `paragraph/3` | Markdown | A paragraph (or list-item) of body text |
| `example_defines/5` | Markdown | A `defines/5`-equivalent, but from inside a fenced code sample |
| `example_calls/5` | Markdown | A `calls/5`-equivalent, but from inside a fenced code sample |
| `config_value/4` | TOML, JSON | A dotted key path resolving to a scalar value |
| `config_section/3` | TOML, JSON | A named table/object container exists |
| `rust_function/9` | Rust | Function/method declaration with source-span identity, syntactic kind, context, and visibility |
| `rust_module/6` | Rust | Module declaration, parent context, inline/external form, and visibility |
| `rust_use/4` | Rust | Raw path and containing context of a `use` declaration; no resolution implied |
| `rust_visibility/5` | Rust | Explicit public visibility on selected item nodes, keyed by source span |
| `rust_call/5` | Rust | Call site linked to its enclosing function's source-span identity |
| `rust_macro/6` | Rust | Macro invocation site linked to its enclosing function when present |

`ts_syntax_type/8` is emitted by the syntax parser regardless of Node/compiler availability. The `ts_*` checker facts are emitted only for explicitly configured, opt-in TypeScript projects; `ts_analysis/4` and persisted scan metadata distinguish disabled, no-project, unavailable, partial, and failed outcomes. The native adapter currently supports the version-matched TypeScript 7.0.2 binary on selected platforms; an optional Node worker handles older supported compiler APIs. Native compiler/options provenance may be incomplete (`OptionsHash` is unknown). Byte spans are UTF-8 byte offsets. Missing checker facts are not proof that a type is absent, and these facts describe static compiler analysis—not runtime values or general data flow.

Three genuinely different *shapes* of fact live in this one schema:
**code facts** (something with named definitions and call sites),
**Markdown structural facts** (a document's own headings/prose/fences),
and **config facts** (a key path resolving to a value) — see
`docs/tree-sitter-erlang.md` §5.1 for why config data needed a
different shape than code, and why Markdown needed a third one again.

There's also a cross-cutting **type** split, orthogonal to the three
shapes above: every predicate's short, query-literal-matched arguments
(function/module/callee names, file paths, config key paths, language
tags) are Erlang **atoms**; every predicate's free-text argument
(`comment/3`/`doc/5`/`heading/4`/`paragraph/3`'s `Text`,
`config_value/4`'s `Value`) is an Erlang **binary** instead — called out
at each predicate below, with the reasoning under `doc/5`. `defines/5`'s
`Params` is also free text, same reasoning, called out under `defines/5`
itself.

## Code facts: `defines/5`, `calls/5`, `comment/3`, `doc/5`

Produced by `src/ts_extract_erlang.erl`, `src/ts_extract_typescript.erl`,
`src/ts_extract_bash.erl`, `src/ts_extract_rust.erl`, and
`src/ts_extract_clojure.erl`, `src/ts_extract_ruby.erl`, and
`src/ts_extract_python.erl` — one query set
per language (no shared extraction code between them, a deliberate choice
explained in each module's own header). The common predicate names provide
useful shared entry points, but do not erase language-specific semantics.
The exceptions include Erlang's `export/4`, TypeScript's
`export_decl/4`, Rust's additional `rust_*` facts, and Python's
`py_definition/9` and `py_call_site/11` — see below and the corresponding
language-specific sections.

### `defines(Function, Arity, Params, File, Line)`

- **`Function`** — the defined name, as an atom (`charge`, `deploy`).
- **`Arity`** — integer, from the definition node's own argument-list
  field (`function_clause`'s `"args"` field in Erlang,
  `function_declaration`'s `"parameters"` field in TypeScript) — that
  field's *named-child count*. A destructured pattern like `{Y,Z}` or
  `[H|T]` is still one named child, so one argument (confirmed
  empirically: `baz(X, {Y,Z}, [H|T])` → arity 3), matching real
  language semantics, not a naive token count. **`undefined` for Bash**
  — bash functions have no parameter-list grammar node at all; there is
  no arity to report.
- **`Params`** — binary, the argument-list field's own raw source text
  (e.g. `<<"(A, B)">>`, `<<"(word: string)">>`), so a query result shows
  not just how many arguments a function takes but what they are.
  **`undefined` for Bash**, same reason as `Arity`.
- **`File`** — the source file path, as an atom.
- **`Line`** — 1-based line number of the definition.

TypeScript also indexes direct arrow and function-expression initializers of
identifier bindings, such as `const f = (x: number) => x` and
`const f = function inner() {}`. The name and line come from the binding
(`f`, not `inner`); the arity and raw parameter text come from the initializer.
A bare arrow parameter (`x => x`) has arity `1` and `Params = <<"x">>`.
Calls in the initializer are attributed to that binding, and an `async`
initializer emits `async_function/4` with the same name, arity, and binding
line. Wrapped initializers and assignment expressions are not indexed this way.

Module name is still not tracked (`Function` alone, not
`Module:Function/Arity`) — that part of the original Phase 1
simplification remains. Arity **is** now tracked (added after dogfooding
via `docs/lint-queries.md` found the gap): two same-named functions of
*different* arity in the same file (Erlang's `query/2` and `query/3`,
say) used to be indistinguishable from true recursion or genuine
duplication in any query that only looked at `Function` — `.symbolic/rules.pl`'s
`duplicate_name/3`, `self_recursive/3`, `fan_in/3`, `no_local_callers/3`
now key on `Fun`+`Arity` to avoid that.

### Python-only source identities and sites

- `py_definition(Id, Name, Qualified, Kind, Arity, File, Line, StartByte, EndByte)`:
  `Id` is `(File, StartByte, EndByte)`; `Qualified` is a binary lexical path;
  `Kind` is `module_function`, `nested_function` or `method`. `Arity` is
  the number of declared parameter nodes, not a callable's accepted arity.
- `py_call_site(Id, CallerId, Callee, Form, Positional, Keywords, Unpacks,
  File, Line, StartByte, EndByte)`: `Id` has the same span shape; `CallerId`
  is a `py_definition/9` ID or `undefined`. `Callee` is source text as a
  binary; `Form` is `name`, `attribute` or `computed`; `Positional` counts
  explicit positional arguments; `Keywords` is a list of binary keyword
  names; `Unpacks` contains `star_args`, `star_kwargs`, or `bare_generator`.
  All offsets are UTF-8 bytes and ends are exclusive. These facts do not
  assert that a call resolves to a particular function, even when a name
  happens to match a definition. The generic reachability/dead-code rules
  do not use them. See [the Python integration contract](tree-sitter-python.md).

### `export(Function, Arity, File, Line)`

Erlang only — the one code fact of this shape the other two extractors
don't produce, which is why it has its own name instead of extending
`export_decl/4` (further down), and why it is keyed `Fun`+`Arity` like
`defines/5` rather than by a bare binding name.

- **`Function`/`Arity`** — one fact per element of every `-export([...])`
  list: `-export([foo/1, other/0, double/1])` yields three facts, each
  directly joinable with the matching `defines/5`.
- **`Line`** — the element's own row, not the attribute's. A long export
  list wraps across lines, and each `fa` node is anchored separately.

What this is *for*: an exported function has no caller inside the tree you
parsed, by definition — its caller is a test, another module, or the BEAM
dispatching a behaviour callback (`handle_call/3` and friends must be
exported to be reachable at all). Without these facts every one of them
reads as dead code. `.symbolic/rules.pl`'s `entry_point/3` is what reads
`export/4`, and `truly_uncalled/3` is what that keeps honest — on this
repo's own `src/`, all 30 of the original `all_truly_uncalled/1` hits were
exported API or OTP callbacks. See [`lint-queries.md`](lint-queries.md).

`-export_type([...])` deliberately produces nothing: those name *types*,
not functions, and the grammar keeps them in a separate
`export_type_attribute` node — so that is a filter, not a gap.

### `fun_ref(Function, Arity, File, Line)`

Erlang only. One fact per `fun Name/Arity` reference — a **reference
to a local function that is never a `call` node**, so the `calls/5`
family cannot see it. The tree-sitter-erlang node is `internal_fun`
(children `[atom, arity[integer]]`, confirmed by dumping the tree); the
other two fun shapes are deliberately not captured: `external_fun`
(`fun lists:map/2` — a different module's function, not a reference to
a local one) and `anonymous_fun` (names nothing at all).

`File`/`Line` anchor the reference site. Without this family,
`.symbolic/rules.pl`'s `truly_uncalled/3` reported this repo's own live
`scan_one/1` as dead code — `scan_paths/1` calls it as
`parallel_map(fun scan_one/1, Paths)`, invisible to `calls/5`.

### `calls(Caller, CallerArity, CallSpec, File, Line)`

- **`Caller`** — the enclosing definition's name, found by walking
  `node_parent/1` up from the call site to the nearest recognized
  definition node. A call site with **no** enclosing definition produces
  no fact at all. In Erlang that set is exactly the type references inside
  `-spec`/`-callback`/`-type` attributes, which the grammar gives the same
  `call` node as a real call: `file:filename()` in
  `-spec f(file:filename())` parses as `remote <- call <- expr_args <-
  type_sig <- spec`, indistinguishable from a genuine `file:read_file(X)`
  to a query on `(call expr: (remote) @call)`. `ts_extract_erlang`'s
  `call_site/2` drops them. They used to be emitted with
  `Caller = undefined`, which is why `all_risky_calls/1` once reported 25
  filesystem hits across this repo's own `src/` that no code performs:
  `Caller`/`CallerArity` *are* calls/5's first two fields, so an
  unattributed fact can never answer `callers/3` or `callees/2` — it can
  only pollute them.
- **`CallerArity`** — that same enclosing clause's arity (same source and
  same semantics as `defines/5`'s `Arity`, including `undefined` for
  Bash). This is what a call
  site inside `query/1`'s body (which calls `query/2`) needs to stop
  being indistinguishable from a call site genuinely inside `query/2` —
  the other half of the arity-conflation gap `defines/5` alone didn't
  close. `.symbolic/rules.pl`'s `self_recursive/3` is the rule that actually
  needs this: it binds `CallerArity` equal to the definition's own
  `Arity`, requiring the call site to be textually inside *that exact*
  clause, not merely inside some same-named overload.
- **`CallSpec`** — the actual call's shape, and this is where the three
  languages genuinely differ (same pattern `config_value`'s `Path`
  takes per-format, just for a different reason — see below). Every
  shape's last argument is an `ArgCount` (integer): the call site's own
  argument-list field's named-child count — the number of arguments
  actually *passed*, not a validated arity (nothing here confirms it
  matches the callee's `defines` arity; that's a query you can now write
  yourself, joining on `Callee`/`Arity`).

  | Language | `CallSpec` shapes | Example |
  |---|---|---|
  | Erlang | `local(Callee, ArgCount)`, `remote(Module, Function, ArgCount)` | `local(bar, 1)`, `remote(io, format, 2)` |
  | TypeScript | `local(Callee, ArgCount)`, `member(Object, Method, ArgCount)`, `new(Constructor, ArgCount)` | `local(bar, 1)`, `member(console, log, 1)`, `new(RegExp, 1)` |
  | Bash | `local(Command, ArgCount)` only | `local(build, 0)` |
  | Rust | `path(PathText, ArgCount)`, `member(Receiver, Method, ArgCount)` | `path(parse, 1)`, `member(self, save, 1)`, `path('crate::io::read', 1)` |
  | Python | `local(Name, ArgCount)`, `member(Object, Method, ArgCount)` (restricted syntax-only sites) | `local(work, 1)`, `member(client, send, 1)` |

  Bash has no qualified-call syntax (nothing like `mod:fun()` or
  `obj.method()`) to tell a call to a same-script function apart from a
  call to an external program or a shell builtin — so it doesn't
  pretend to know the difference; `local(build, 0)` and `local(rsync, 3)`
  look exactly alike on purpose. Bash's `ArgCount` is also different in
  kind from the other two languages': it's a **word count** following
  the command name (`scp a b c` → `ArgCount` 3), not anything bash
  itself validates against a declared parameter list — bash functions
  accept any number of arguments always.

  Python records only calls inside unique top-level function identities and
  only simple positional call syntax. Keyword, unpacked, nested-function,
  class-method and lambda call sites are omitted; `local`/`member` do not
  establish resolved callees. See [Python integration](tree-sitter-python.md).

  `new(Constructor, ArgCount)` — `new X(...)`, modeled as one more
  `CallSpec` shape rather than a separate fact family, since it's
  conceptually a call, just spelled with `new`. Only a bare-identifier
  `Constructor` is tracked (`new foo.Bar()`'s qualified constructor is
  skipped, not mis-tracked). `new Baz` (no parens at all — real, legal
  TypeScript) gets `ArgCount` 0, same as `new Baz()` — its `arguments`
  field is null, and `symbolic_ts:node_named_child_count/1` on a null
  node **segfaults the whole BEAM process**, not a catchable Erlang
  error, confirmed the hard way; `ts_extract_typescript.erl`'s
  `new_expr_arg_count/1` checks `node_is_null/1` first specifically
  because of this. A bare call with no `new` at all (`RegExp(...)`)
  needs no special handling — it's already `local(RegExp, ArgCount)`
  via the existing `call_expression` query, unchanged.
- **`File`**, **`Line`** — same meaning as in `defines/5`, `Line` is the
  call site's own line.

### `bare_new(Caller, CallerArity, Constructor, File, Line)`

Only when a `new X()`'s constructed value is discarded outright — its
immediate parent is an `expression_statement`, e.g. `new Logger();` as
its own statement, not `const x = new Logger();` or `if (new Foo())`.
The one thing about a `new` expression that `calls/5`'s `new(...)`
shape alone can't answer: whether the constructed value goes anywhere.
Powers `.symbolic/rules.pl`'s `no_new/4` specifically — every other
`new`-expression rule (`no_new_wrapper/5`, `no_new_func/4`,
`no_object_constructor/4`, `prefer_regex_literal/4`,
`lowercase_constructor/5`) needs nothing beyond `calls/5`'s existing
shape. TypeScript only.

### `comment(File, Line, Text)`

Every comment node, unconditionally — whether or not it documents
anything. `Text` is the comment's content with its language's own
comment-marker syntax stripped (`%`/`%%` for Erlang, `//`/`/** */` for
TypeScript, `#` for Bash; Clojure retains its `;` marker; Ruby and Python retain their `#` marker) and, for a multi-line run (consecutive `//`
lines, or a multi-line `/** ... */` block), joined into a single space-
separated line — legally a JSON string (and a quoted Prolog atom) *can*
contain a raw newline, but nothing else this project emits does, and
there's no benefit to being the exception. Clojure support is currently
`.clj` only and emits comments only; `tree-sitter-clojure` recognizes
reader-level primitives, not semantic forms such as `defn`, so this
extractor deliberately emits no Clojure `defines/5` or `calls/5` facts. Ruby
emits method definitions, syntactically nested calls, and comments. Its
`defines/5` arity counts declared parameter nodes (including optional or
rest parameters as one each), not Ruby's runtime `Method#arity` value;
receiver calls use the shared `{member, Receiver, Method, Arity}` shape.
Python emits named definitions, `#` comments and only conservatively
representable syntactic call sites; docstrings are not comments, and invalid
syntax/non-UTF-8 source marks a file failed. See [Python integration](tree-sitter-python.md).

`Text` is an Erlang **binary**, not an atom — see the shared caveat
below.

### `doc(Function, Arity, File, Line, Text)`

Only emitted when a comment (or a contiguous *run* of them) sits
immediately before a recognized definition node — found via sibling
navigation (`node_next_sibling/1`/`node_prev_sibling/1`), not the
`node_parent/1` walk `calls/5` uses, since a comment is a *sibling* of
what it documents, not a child of it. `Arity` has the same meaning and
the same `undefined`-for-Bash exception as `defines/5`'s — a doc
comment has the identical same-name-different-arity ambiguity, fixed
the same way. `Line` is the **definition's** line (so it joins cleanly
with that function's own `defines/5` fact), not the comment's own line.
A comment with nothing recognizable following it (the last thing in a
file, or followed by something that isn't a function) gets a
`comment/3` fact and no `doc/5` fact at all. `Text` is a binary, same
as `comment/3`.

**Shared caveat across all three languages, worth knowing before
walking siblings yourself:** `node_next_sibling/1`/`node_prev_sibling/1`
return the bare atom `undefined` when there's no such sibling — *not* a
null resource checked via `node_is_null/1`, unlike `node_parent/1`.
Calling `node_is_null/1` on `undefined` raises `badarg`. See
`docs/tree-sitter-erlang.md` §6.

**Shared caveat on `Text`'s type: binary, not atom, and unbounded.**
`comment/3` and `doc/5`'s `Text` — and `heading/4`/`paragraph/3`'s
`Text` and `config_value/4`'s `Value` below — are Erlang **binaries**
(`ts_extract_text:to_text/1`), not atoms. Free text like this is
substring-searched with `sub_text/5` (`src/symbolic_prolog_lib.erl`), a
separate native predicate from `sub_atom/5` rather than a shared one
with a loose type check — precisely because it's a binary, unlike an
identifier atom (a function name, a file path), and there's no reason to
force it through `list_to_atom/1` to make one predicate cover both. That
used to truncate at 200 characters (Erlang atoms are capped at 255
bytes, hit for real during dogfooding on a long doc-comment run) — as a
binary it no longer needs to. **Identifier-like atoms elsewhere in this
schema are still truncated at 200 characters** the same way
(`ts_extract_text:to_atom/1`) — that's a genuinely different helper,
kept separate for exactly this reason.

### `doc_tag(Function, Arity, TagName, Type, Name, Description, File, Line)`

`doc/5` says a comment documents a function and gives its flattened
text; this says what the comment's own `@`-tags actually structured —
produced by `src/ts_extract_jsdoc.erl`, a second tree-sitter grammar
(`tree-sitter-jsdoc`, `symbolic_ts:tree_sitter_jsdoc/0`) applied not to a
whole file but to one `doc/5` comment's own raw text, called directly
from `ts_extract_typescript.erl`'s `docs/4` — the same "re-parse a
substring through another extractor" shape `example_defines/5` already
uses for fenced Markdown code, just with a grammar dedicated to the
substring instead of reusing a whole-file one. **TypeScript only, and
only for a genuine `/** ... */` block** — a `//`-run or a tag-less
`/** */` comment (no `@`-anything, just prose) produces `doc/5` as
normal but zero `doc_tag/8` facts; the grammar's own `_begin`/`_end`
rules require the real delimiters to parse at all.

- **`Function`/`Arity`/`File`** — the same attribution as the `doc/5`
  fact this tag's comment produced, not anything re-derived from the tag
  itself.
- **`TagName`** — the raw `@`-prefixed atom exactly as written
  (`` '@param' ``, `` '@returns' ``, `` '@deprecated' ``). **Not
  normalized** — `` '@return' `` and `` '@returns' `` are both real,
  common spellings and stay distinct; a query that cares about either
  checks both (`.symbolic/rules.pl`'s `missing_return_doc/3` does).
- **`Type`** — the raw text inside a tag's `{...}` (`<<"number">>`,
  `<<"Array<string>">>`), or the atom `none` if the tag has no type
  annotation.
- **`Name`** — the tagged expression's raw text: a bare identifier
  (`<<"a">>`), a qualified/member/path/array expression
  (`<<"options.foo">>`), or a bracketed optional parameter (`<<"[b=1]">>`,
  brackets and default value both kept verbatim) — or `none` for a tag
  with no name position at all (`@returns`, `@deprecated`).
- **`Description`** — the tag's own trailing free text, or `none`.
  Already stripped of the comment's `/** */`/leading-`*` syntax by the
  grammar's own tokenizer (confirmed empirically) — unlike `doc/5`'s
  flattened `Text`, no separate cleanup pass is needed here.
- **`Line`** — a real file line: the comment's own `doc/5` `Line` (its
  attribution target's line) is not what this uses — it's the comment's
  own *first* line plus the tag's row *within* the re-parsed comment
  string, since the grammar parses the comment in isolation and has no
  notion of the surrounding file's line numbers.

Same `existence_error`-on-zero-clauses guard as every other fact family
above — one sentinel clause in `.symbolic/rules.pl`.

### `branch(Function, Arity, Kind, File, Line)`

A decision point (an `if`, a loop, a `case`/`switch` arm, a
short-circuit `&&`/`||`, ...) inside `Function` — the raw material for
real, McCabe-style complexity (`.symbolic/rules.pl`'s `real_complexity/4`),
as opposed to `too_complex/3`'s fan-out-based proxy. `Function`/`Arity`
have the same meaning as `defines/5`'s (including `undefined` for
Bash's `Arity`), found via the same caller-attribution walk-up `calls/5`
uses. `Kind` is the raw, language-specific construct name (an atom) —
deliberately not forced into one shared cross-language taxonomy, the
same reasoning `calls/5`'s per-language `CallSpec` shapes above aren't
unified either:

| Language | `Kind` values | Notes |
|---|---|---|
| Erlang | `cr_clause`, `if_clause`, `receive_after` | `cr_clause` covers **both** `case ... of` arms and `receive` arms (confirmed: same grammar node for both). `andalso`/`orelse` aren't captured yet — unverified whether the grammar exposes an addressable operator field the way TypeScript's does. |
| TypeScript | `'if'`, `'for'`, `'while'`, `ternary`, `switch_case`, `'catch'`, `'and'`, `'or'` | `if` alone covers `else if` too — tree-sitter nests it as another `if_statement` inside an `else_clause`, so a plain trailing `else` correctly adds nothing. `switch_case`, not `switch_default`, for the same reason. `'and'`/`'or'` come from `binary_expression`'s addressable `operator` field, isolating `&&`/`||` from every other binary operator. |
| Bash | `'if'`, `elif`, `'for'`, `'while'`, `case_item` | `elif_clause` needs its **own** query: unlike TypeScript, an entire `if`/`elif`/`elif`/`else` chain is *one* `if_statement` node, with each `elif` a sibling clause inside it, not a nested `if_statement` — `if_statement` alone would only ever count the first `if`. `case_item` includes the `*)` wildcard/default arm too, since Bash's grammar doesn't structurally distinguish it. `&&`/`||` chaining (a `list` node) isn't captured yet — the operator isn't a named child or an addressable field the way TypeScript's `operator` field is. |

**A real, documented limitation, not a bug**: facts in this schema
dedupe by tuple equality (`lists:usort/1` in every extractor), keyed on
`Line`, not on a per-node byte offset — two decision points that land
on the exact same source line (e.g. `if a -> x; true -> y end` written
all on one line) collapse into a single `branch/5` fact, undercounting
`real_complexity/4` by one in that case. Rare in normally-formatted
code.

**Also worth knowing**: `real_complexity/4` calls `branch/5` even for a
function with zero real decision points, and erlog raises
`existence_error` — not a clean empty result — for a predicate with no
clauses *at all* in the whole database (not per-function; per-database).
A source tree that happens to have no `if`/`for`/`case`/etc. anywhere
would hit this on every query. `.symbolic/rules.pl` works around it with
one sentinel clause, `branch(none, 0, none, none, 0) :- fail.` — always
present, never satisfiable by a real query (its `Fun` is the atom
`none`, and its body is unconditionally `fail` regardless), whose only
job is to make `branch/5` "exist" so `findall/3` over it fails cleanly
instead of erroring. The exact same issue already existed for
`stale_doc_example/4` below (`example_defines/5` has zero clauses
whenever no Markdown got parsed alongside the code) — pre-existing,
left unfixed here, since it's a separate predicate outside this change.

### `expr/6`, `expr_operator/2`, `expr_operand/3`, `literal/7`, `expr_ref/6`

`branch/5` says a decision point *exists* — this family says what it
actually compares. `Function`/`Arity` mean the same as everywhere else
in this schema (found via the same caller-attribution walk-up
`calls/5`/`branch/5` use); Erlang and TypeScript only for now (Bash's
`test_command`/`binary_expression` shape, seen while building
`branch/5`, needs its own research pass).

- **`expr(Id, Function, Arity, Kind, File, Line)`** — `Kind` is
  `binary` or `unary`, or `call`: every `calls/5` site — Erlang's local
  and remote, TypeScript's local/member/new — also gets a `Kind = call`
  `expr/6` fact for its own call node, so a call's arguments can be
  walked the same way a comparison's operands are. `calls/5` alone only
  ever carries `ArgCount` (an integer), never the argument *values* —
  this is what closes that gap, e.g. recovering the literal path string
  a plain `filename:join(Dir, "serve.log")` (Erlang) or
  `fs.writeFileSync(path, "out.log")` (TypeScript) call was made with.
  TypeScript's paren-less `new Foo` has no "arguments" node at all
  (confirmed empirically, same guard `new_expr_arg_count/1` already
  needed for `ArgCount`) — no `Kind=call` fact is emitted for it, same
  as for zero arguments there's simply no `expr_operand/3` to walk. See
  `.symbolic/rules.pl`'s `call_arg_literal/8` and `call_arg_ref/7`.
- **`expr_operator(Id, Op)`** — the actual operator, an atom
  (`'=='`, `'&&'`, `'-'`, `'andalso'`, ...). TypeScript reads this
  directly off `binary_expression`'s addressable `operator` field —
  one generic query captures every operator at once. Erlang's
  `binary_op_expr` has **no such field** (confirmed: `node_child_by_field_name`
  returns null for `"left"`/`"right"`/`"operator"` there) — one
  literal-token query per known operator instead (confirmed working:
  `(binary_op_expr "andalso") @b` matches correctly), scoped today to
  comparisons (`==`, `/=`, `=:=`, `=/=`, `<`, `>`, `>=`, `=<`) and
  logical operators (`and`, `or`, `andalso`, `orelse`) — arithmetic is
  the same mechanism, just unbuilt. For a `Kind = call` `expr/6`, `Op`
  is **not** an atom — it's the exact same `CallSpec` term `calls/5`'s
  own third field carries (Erlang: `{local, Callee, ArgCount}` or
  `{remote, Module, Function, ArgCount}`; TypeScript: those same shapes
  plus `{member, Object, Method, ArgCount}` and `{new, Constructor,
  ArgCount}`), deliberately reused rather than inventing a second
  vocabulary for "which call was this."
- **`expr_operand(Id, Role, ChildId)`** — `Role` is `left`/`right` for
  a binary expression, `operand` for a unary one, or (for a `Kind = call`
  `expr/6`) a **0-based integer argument index** — `ChildId` may itself
  be another `expr/6`'s `Id` (a nested expression — no special handling
  needed, since the top-level query already matches every occurrence
  regardless of nesting depth), a `literal/7`'s `Id`, or an
  `expr_ref/6`'s `Id`.
- **`literal(Id, Function, Arity, LitKind, Value, File, Line)`** —
  `LitKind` is `number`/`string`/`boolean`/`null` for TypeScript,
  `integer`/`float`/`atom`/`string` for Erlang (Erlang's `true`/`false`
  are ordinary atoms, not a distinct boolean type, so they come back as
  `LitKind = atom`, not invented as `boolean`). `Value` for a number is
  a real Erlang number (arithmetic-ready in Prolog); for a string it's
  a binary, same reasoning as `comment/3`'s `Text`. Erlang's `string`
  node text includes the surrounding quotes (confirmed empirically);
  the extractor strips exactly the outer pair (`strip_quotes/1` in
  `ts_extract_erlang.erl`) but does **not** unescape `\"`/`\n`/etc.
  inside — a real, deliberate limit, not an oversight, same status as
  `parse_number/1`'s own open numeric edge cases. No prefix/pattern
  matching on a string literal's content is possible yet either way
  (revisiting that means reopening the atom-truncation risk this
  project already resolved once for identifiers).
- **`expr_ref(Id, Function, Arity, Name, File, Line)`** — a bare
  identifier (`identifier` in TypeScript, `var` in Erlang) used as an
  operand. Not scope/binding resolution — just "this position holds a
  reference to this name," nothing about which declaration it resolves
  to.

**`Id` is new: a `{File, StartByte, EndByte}` byte span, not
`(Function, Arity, File, Line)`.** Every other fact in this schema gets
away with that as its natural key; this family can't, because a rule
needs to reference *one specific operand of one specific expression*,
and two of them routinely share a `Line`. It also can't be `{File,
StartByte}` alone — **a real bug found by actually running this**, not
a hypothetical: a binary expression and its own leftmost operand
routinely start at the *same* byte (`x == x` — the expression and its
left `x` both start where `x` starts), so start-byte alone collided
until `EndByte` was added to disambiguate. A program and its only child
can still share a byte range. Module scopes handle that case below.

**Same `existence_error`-on-zero-clauses caveat as `branch/5`** (see
that section above) applies to all five predicates here — a codebase
with no expressions of some kind has zero clauses for that predicate,
and erlog errors rather than failing cleanly. `.symbolic/rules.pl` has
one sentinel clause per predicate in this family, the same fix.

### `scope/4`, `var_decl/6`, `var_ref/6`, `resolves_to/2`

The biggest structural gap in this schema until now: every other fact
family is about *functions* — a definition, a call, a decision point,
an expression inside one. This family is about *variables*, and it's
**TypeScript-only** — Erlang's variable model (single-assignment,
pattern-bound, no `var`/`let`/`const` distinction, no mutation) is
different enough to need its own separate design, not guessed at here.

- **`scope(ScopeId, Kind, ParentScopeId, File)`** — `Kind` is
  `function` (a `function_declaration`/`function_expression`/arrow
  function's own parameters + body, as one unit — no extra scope layer
  for a function's *immediate* body block), `block` (any other
  `statement_block`, or a `for_statement`'s own header), or `module`
  (the file's top level). `ParentScopeId` is the atom `none` only for
  the module scope. The module reserves `{File, 0, 0}` so a function or
  block covering the entire file keeps its own span and a distinct parent.
- **`var_decl(Id, Name, Kind, ScopeId, File, Line)`** — `Kind` is
  `` 'var' ``, `` 'let' `` (a reserved word in Erlang, so always the
  quoted atom), `const`, `param`, or `import` (an import binding — see
  `import_decl/4` below; deliberately the same fact shape, not a
  parallel one, so `unused_var/4`/`shadowed_var/5`/etc. in
  `.symbolic/rules.pl` already apply to an unused or shadowed import
  with no extra rule needed). A `var` declaration's `ScopeId` is
  the nearest enclosing **function**-or-module scope (hoisting past any
  block boundaries in between); `` 'let' ``/`const`/`param` stay in the
  immediate enclosing scope; `import` is always the **module** scope,
  since ES imports are always top-level. Only a plain-identifier
  declaration name — a destructured one (`let {a, b} = x`) is silently
  not tracked, not mis-tracked.
- **`var_ref(Id, Name, ScopeId, RefKind, File, Line)`** — `RefKind` is
  `read` (the default — includes a call's own callee identifier, e.g.
  `foo()`, since that's a legitimate use of a locally-declared `foo`
  for this purpose, alongside whatever `calls/5` separately records),
  `write` (a plain assignment's left side), or `read_write` (`+=` and
  friends — it reads the old value too). Only a plain-identifier
  assignment target is tracked, same destructuring exclusion as
  `var_decl/6`.
- **`resolves_to(RefId, DeclId)`** — which declaration a reference
  actually binds to, or the atom `undefined` if none does. **Computed
  once by the extractor at parse time** (a real scope-chain walk over
  the tree it just built), not left for a query to re-derive — the same
  design choice `calls/5`'s `caller_info/2` walk-up already makes for
  attribution, just for a harder question. Verified against a
  deliberately tricky real snippet (not a toy case): a block-scoped
  `let x` correctly shadowed by a nested block's own `let x` (a
  reference *inside* that block resolves to the *inner* one, one
  *outside* it to the outer one), and a `var`/`` 'let' `` each read from
  two scope levels down inside a `for`-loop's own nested body block,
  both correctly walking up through the loop's scope to the declaration
  beyond it.

**`resolves_to(Ref, undefined)` alone is not proof of a bug.** It means
"not declared in anything this walk tracked" — which includes every
real global (`console`, `Math`, `window`, ...), not just a genuine
undeclared-variable mistake. `.symbolic/rules.pl`'s `undeclared_var/4`
is what actually turns this into a trustworthy `no-undef`-style check,
by excluding everything in its own `known_global/1` allowlist first —
query `resolves_to/2` directly and you'll see every real global listed
as `undefined` too.

- **`var_decl_initialized(Id)`** — that a `var_decl/6` (of `var`/`` 'let' ``/
  `const`, never `param`) has a "value" — present only when the
  declarator was actually initialized (`let x = 1`, not a bare `let x;`).
  Exists specifically so `.symbolic/rules.pl`'s `prefer_const/4` never
  suggests `const x;` for a declaration that has no initializer to
  give it, which isn't valid syntax.

Same `existence_error`-on-zero-clauses guard as `branch/5`/`expr/6` —
one sentinel clause per predicate in `.symbolic/rules.pl`.

### `import_decl(Module, File, Line)`, `export_decl(Name, Kind, File, Line)`

An import binding itself is a `var_decl/6` (`Kind = import`, above) —
these two facts exist for what that alone can't answer: which
**module** a name came from, and what a file makes **public**.
TypeScript only.

- **`import_decl`** — one fact per `import_statement`, regardless of
  how many (if any) bindings it introduces: a default import, one or
  more named imports (with or without an alias), a namespace import
  (`* as ns`), and a side-effect-only import (`import "./x";`, no
  binding at all) all still produce exactly one `import_decl/4`.
  `Module` is the raw source string, as an atom (`lodash`, `./bar`).
- **`export_decl`** — `Kind` is `named` (a wrapped declaration, e.g.
  `export const x = 1` — one fact per declarator, so `export const a =
  1, b = 2;` is two; or a re-export specifier, e.g. `export { a, b as
  d };` — `Name` is `a` for the first, `d` for the second, since the
  **alias**, not the original local name, is what's actually made
  public), `default` (`Name` is always the literal atom `` 'default' ``
  — the export *slot's* own reserved name in ES module semantics, not
  whatever expression happens to fill it), or `wildcard`
  (`export * from "...";` — `Name` is `undefined`, there's no specific
  name at all). A wrapped declaration (`export function f() {}`)
  produces no special attribution walk of its own — its `declaration`
  field is a real `function_declaration`/`lexical_declaration` node,
  already walked normally, so its `defines/5`/`var_decl/6` facts exist
  exactly as if `export` weren't there at all.

**A real bug found by actually running this against a file that both
imports and later references a name, not a hypothetical**: import
bindings used to be computed *after* `resolve_refs/3` already ran, so
no reference to an imported name resolved to anything anywhere in the
file — every one came back `resolves_to(_, undefined)`, indistinguishable
from a genuinely undeclared name. Fixed by computing import bindings
first and folding them into the same declaration set the resolver
consults.

A re-export specifier's alias (`export { b as d }`'s `d`) is
deliberately never visited as a reference by the scope walk — it isn't
one; `d` is just the chosen public name, not a local variable named
`d`. Only the specifier's *first* name (`b`, a real reference to an
existing local binding) is walked normally.

`sort-imports` is deliberately not built on top of these — it needs
each binding tied back to *which import statement* introduced it, a
per-statement grouping key `var_decl/6` alone doesn't give cheaply, and
it's the most purely stylistic rule in this group. A reasoned skip, not
an oversight.

### `stmt_block/6`, `stmt/6`, `last_switch_case/1`, `braceless_body/5`, `return_stmt/5`

Statement/block *structure*, as opposed to expression content
(`expr/6`, above) — **TypeScript only**, same reasoning as `scope/4`:
Erlang has no brace-optional `if`/`for`/`while`, and no separate
`return` statement at all.

- **`stmt_block(BlockId, Fun, Arity, Kind, File, Line)`** — `Kind` is
  `block` (a real `{}` `statement_block`), `switch_case`, or
  `switch_default` — the latter two have no wrapping block node at all;
  their own children *are* their statement list directly, confirmed
  empirically. A flat query matches every block at every nesting depth
  independently, same as `branch/5`'s `if_statement` matching both an
  outer and a nested `else if` on its own.
- **`stmt(Id, BlockId, Index, Kind, File, Line)`** — one fact per direct
  statement inside a `stmt_block/6`, in source order. `Index` is the
  statement's raw position among *all* the block's named children,
  **not renumbered** after any exclusion below — a `switch_case` whose
  own case-value expression sits at index 0 has its first real
  statement at index 1, not 0. `Kind` is the statement's raw node type
  as an atom (`return_statement`, `expression_statement`, ...) — no
  curated allow-list, since the rules built on this only ever check
  whether a `Kind` is one of the four *terminator* kinds
  (`return_statement`/`throw_statement`/`break_statement`/
  `continue_statement`, `terminator_kind/1` in `.symbolic/rules.pl`).
  Two exclusions, both found as real bugs while building this rather
  than guessed in advance: a **comment** is an ordinary named child of
  its enclosing block (same fact this module's doc-comment code already
  relies on), so a trailing comment after a `return` would otherwise
  look like unreachable code; a `switch_case`'s own **case-value**
  expression (the `1` in `case 1:`, its own addressable `"value"`
  field, matched by byte-span identity rather than position) would
  otherwise count as a "statement," permanently defeating the
  empty-case-stacking exemption below.
- **`last_switch_case(BlockId)`** — present only when nothing
  case/default-shaped follows this `switch_case`/`switch_default` —
  checked via its own next sibling, not by assuming only the literal
  last clause in source needs it: a real `switch` can have `default`
  anywhere, not just last.
- **`braceless_body(Fun, Arity, Kind, File, Line)`** — `Kind` is `if`,
  `else`, `for`, or `while`. One fact per construct whose body is a
  single bare statement rather than a real `{}` block.
  `if_statement`'s `consequence` field holds its statement directly,
  but its `alternative` field is always wrapped in an `else_clause`
  node first (confirmed empirically, unlike `consequence`) — unwrapped
  before the same brace check applies. An `else if` chain (the
  `else_clause`'s own child is itself an `if_statement`) is never
  reported for the `else` branch itself — that's ordinary chaining, and
  the nested `if` is checked independently for its own
  `consequence`/`alternative`.
- **`return_stmt(Fun, Arity, HasValue, File, Line)`** — `HasValue` is
  `true` for `return x;`, `false` for a bare `return;` (zero named
  children, confirmed empirically). Deliberately flat, no
  control-flow-path analysis: real `consistent-return` semantics just
  check whether every `return` in *one function* agrees on whether it
  specifies a value, not whether every code path returns one.
- **`return_object_key(Fun, Arity, Key, File, ReturnLine, KeyLine)`** —
  present when an object's property key is structurally inside a valued
  `return_statement`, before crossing a nested function boundary. It
  links a multiline return to the key's own line without joining every
  mention in the function to every return. This is syntax structure only;
  it says nothing about the property's value, data flow, or runtime result.

Same `existence_error`-on-zero-clauses guard as every other fact family
above — one sentinel clause per predicate in `.symbolic/rules.pl`.

An empty `case`/`default` (no `stmt/6` facts at all) immediately
stacking into the next one (`case 1: case 2: foo(); break;`) is
idiomatic, not a bug — `no_fallthrough_case/5` in `.symbolic/rules.pl`
only flags a clause that *has* statements whose last one isn't a
terminator, never a genuinely empty one. An empty function **body**
specifically is deliberately not flagged by anything here either —
`no-empty-function` needs the function's own emptiness, a different
judgment call than a `{}` block being empty, and isn't built.

## Markdown structural facts

Produced by `src/ts_extract_markdown.erl`, using tree-sitter-markdown's
**block** grammar only (see `docs/tree-sitter-markdown.md` for the
still-open inline-grammar/`link/4` work this doesn't cover).

### `heading(File, Level, Text, Line)`

- **`Level`** — 1–6 for an ATX (`#`) heading, from the number of `#`
  characters; 1 or 2 for a setext heading (`Title` on one line, a
  `===`/`---` underline on the next — CommonMark only ever gives setext
  two levels).
- **`Text`** — the heading's own text, trimmed. A binary, not an atom —
  see the shared caveat under `doc/5` above.

### `section(File, Level, StartLine, EndLine)`

A heading plus everything under it — the block grammar's own `section`
node, nested by level exactly like a real CommonMark document outline
(confirmed against a real fixture: a `# H1`/`## H2`/`# H1b` sequence
nests the `## H2` section INSIDE the `# H1` one, not as a sibling; a
level-1 heading's own section only ends at the next level-1 heading, so
it can span the rest of the document if no second one exists). This is
the one fact here that relates anything to *which heading it's under* —
every other markdown fact is otherwise flat. `EndLine` is tree-sitter's
own end point row used directly as a 1-based number, no `+1` the way
every `StartLine` here gets — the 0-based row of the first EXCLUDED
line is numerically identical to the 1-based number of the LAST
included one.

### `code_block(File, Lang, Line)`

- **`Lang`** — the fence's declared language tag as an atom (`erlang`,
  `sh`, `ts`), or the atom `none` for a bare ``` fence with no tag, or
  for an indented code block (which never declares one at all).
- **`Line`** — the fence's (or indented block's) own opening line.

### `paragraph(File, Text, Line)`

- **`Text`** — the paragraph's text (a binary, not an atom — see the
  shared caveat under `doc/5` above). A soft-wrapped paragraph (multiple
  source lines, no blank line between them) is still *one* fact, its
  embedded newline collapsed into a single space, the same cleaning
  `comment/3`'s multi-line runs get.

**Real quirk, not filtered out:** this grammar also parses a list
item's own content as a `paragraph` node, so list-item text shows up as
`paragraph/3` facts too — extracted as the grammar actually names
things, not a hand-picked notion of "real" paragraphs.

### `list_item(File, Ordered, Checked, Line)`

Additive to `paragraph/3` above, not a replacement for it.

- **`Ordered`** — `ordered` (a `1.`/`1)` marker) or `unordered` (`-`/`+`/
  `*`).
- **`Checked`** — `checked`/`unchecked` for a GFM task-list item
  (`- [x] ...`/`- [ ] ...`), or `none` for an ordinary item.

### `table(File, Line)` / `table_row(File, TableLine, RowIndex, Line)` / `table_cell(File, TableLine, Row, Col, Text, Line)`

A GFM pipe table. `TableLine` (the table's own opening line) is the join
key across all three, since one file can hold more than one table.
`RowIndex`/`Row` 0 is always the header row; the `| --- | --- |`
delimiter row is skipped entirely — it names no real column data, so it
gets no `table_row`/`table_cell` facts at all. `Text` is trimmed (a
pipe table's own cell text keeps its column-alignment padding
otherwise).

### `blockquote(File, Text, Line)`

Not `paragraph/3`'s free `node_text/2` span: the grammar only excludes
a `>` block quote's own FIRST line's marker (a separate sibling node);
a continuation line's own `> ` stays embedded in whatever contains it,
confirmed directly against a real two-line quote. `blockquote/3` strips
a leading `>` (and one following space, if present) from every line
itself before the usual multi-line collapse, rather than trusting the
grammar to have already done it.

### `link_definition(File, Label, Destination, Title, Line)`

A reference-style link *definition* (`[label]: destination "title"`),
not a *use* — see `docs/tree-sitter-markdown.md` for why a real inline
`[text](url)` link still needs the (unbuilt) inline grammar while this
doesn't. `Label`/`Destination`/`Title` have their wrapping punctuation
(`[`/`]`, `<`/`>`, and whichever of `"..."`/`'...'`/`(...)` the title
used) stripped before becoming a fact. `Title` is the atom `none` when
the definition gives none.

## Markdown example facts: re-extracting fenced code

### `example_defines(Function, Arity, Params, File, Line)` / `example_calls(Caller, CallerArity, CallSpec, File, Line)`

For a fenced code block tagged `erlang`, `ts`, `typescript`, `sh`, or
`bash`, the block's own text is re-parsed by the *real* language
extractor (`text/2`, the same entry point `ts_extract_erlang.erl` etc.
expose for this purpose), with `File` set to the **Markdown file**
(not a synthetic path) and `Line` offset back to that file's real line
numbers.

**Deliberately different predicate names than `defines/5`/`calls/5`**,
not the same predicates reused with an `.md` `File` — this project's
whole value proposition is a fact base worth trusting ("a real fact
base, not a grep result"), and conflating "this function really exists
in the codebase" with "a doc's example happened to show a function of
this name" would undercut that directly. The split makes the actual
motivating check trivial:

```prolog
stale_doc_example(Fun, Arity, DocFile, Line) :-
    example_defines(Fun, Arity, _Params, DocFile, Line),
    \+ defines(Fun, Arity, _, _, _).
```

`comment/3`/`doc/5` are **not** extracted from embedded snippets — a
fragment's own comments aren't the point, and doc-comment attribution
inside an illustrative example adds noise without answering the
question this feature exists for (see `docs/agent-examples.md` for the
full worked scenario).

## Config facts: `config_value/4`, `config_section/3`

Produced by `src/ts_extract_toml.erl` and `src/ts_extract_json.erl` —
**shared predicate names on purpose**, the config-format analogue of
`defines`/`calls` being shared across five programming languages: "a
dotted key path resolves to this value" is the same question regardless
of whether the file is a `Cargo.toml` or a `package.json`.

### `config_value(File, Path, Value, Line)`

- **`Path`** — the fully dotted key path as one atom
  (`'dependencies.serde'`), built by real recursive descent through
  nested tables/objects — there's no flat tree-sitter query that could
  produce a multi-level path directly, unlike every code-fact predicate
  above.
- **`Value`** — the leaf's raw text (quotes stripped for strings) as a
  binary, not an atom — see the shared caveat under `doc/5` above.
  **Array values are captured whole, as one opaque leaf** — the array's
  own raw source text, not walked element-by-element. A real, deliberate
  scope limit for both formats, not a missing case.

### `config_section(File, Path, Line)`

A named container was opened along the way: a TOML `table`,
`table_array_element`, or `inline_table`; a JSON `object`. The
anonymous document root doesn't get a fact (it has no path worth
naming). A repeated TOML `[[section]]` (array-of-tables) or a JSON
array of objects produces multiple `config_section`/`config_value`
facts **sharing the same `Path`**, each with its own `Line` — the
correct shape for "list every host across all `[[servers]]` blocks,"
since this pass doesn't do numeric array indexing.

## Normalized callable declaration: `function_decl/7`

`function_decl(Id, Language, Name, Arity, Kind, File, Line)` is an
additive common view of selected named callable syntax in Erlang,
TypeScript, and Rust. `Id` is `{File, StartByte, EndByte}` and is unique
within the parsed source snapshot, not stable across edits. `Language` is
`erlang`, `typescript`, or `rust`; `Name` and `Arity` have the meanings
used by `defines/5`; `Kind` preserves the syntax distinction rather than
pretending every language has the same declaration model:

- Erlang: `clause`, one fact per `function_clause` (multi-clause
  functions therefore have multiple records).
- TypeScript: `function` or `generator_function` for declarations;
  `arrow_function` or `function_expression` for direct variable-bound
  initializers. For these initializers the ID spans the function expression
  itself, while the name and line identify the binding.
- Rust: `function`, `method`, `trait_method`, `trait_signature`, or
  `declaration`, as described under `rust_function/9`.

This predicate normalizes tuple shape and provides a cross-language
query surface; it does not assert equivalent declaration semantics or
complete language coverage. In particular, TypeScript class methods are
not yet included. Existing `defines/5` remains supported and unchanged.

## Rust facts: syntax-level functions, modules, imports, and calls

Produced by `src/ts_extract_rust.erl`. Rust facts come from the
`tree-sitter-rust` concrete syntax tree. They are syntactic evidence only:
there is no macro expansion, type checking, or cross-file name resolution.

Rust emits `defines/5` for `function_item` and
`function_signature_item` nodes. The name and arity are syntactic; arity is
the number of named children in `parameters`, including `self` when
present. `Params` is the raw parameter-list source text. Because
`defines/5` has no containing-module or impl identity, `rust_function/9`
adds that context and a source-span identity:

### `rust_function(Id, Name, Arity, Params, Kind, Context, Visibility, File, Line)`

`Id` is `{File, StartByte, EndByte}`, unique for that item in this parse
but not stable across edits. `Kind` is `function`, `method`,
`trait_method`, `trait_signature`, or `declaration`. `Context` is a binary
containing the enclosing inline modules, traits, and/or impl type text;
it is descriptive syntax, not a canonical Rust path. `Visibility` is
`private`, `public`, `{public, crate}`, `{public, super}`, or
`{public_in, PathText}`. `File` and `Line` follow the conventions of
`defines/5`.

### `rust_module(Name, ParentContext, Form, Visibility, File, Line)`

One fact per `mod_item`. `Form` is `inline` when the item has a body and
`external` otherwise. `ParentContext` is the enclosing module/trait/impl
context as descriptive binary text (empty binary at file scope).
`Visibility` uses the same values as `rust_function/9`. External module
contents are not followed; a `mod name;` fact describes only that
in-file declaration.

### `rust_use(PathText, Context, File, Line)`

The raw imported syntax after `use` and before the terminating semicolon,
as a binary. `Context` is the descriptive parent module/trait/impl
context used by `rust_function/9` and `rust_module/6` (empty at file
scope). Grouped imports and aliases remain raw syntax. This does not
resolve a path or enumerate individual imported bindings.

### `rust_visibility(Id, Kind, Visibility, File, Line)`

Emitted only for explicitly public item nodes among functions, function
signatures, modules, structs, enums, unions, traits, type aliases,
constants, and statics. `Kind` is the grammar node type as an atom; `Id`
is the item's `{File, StartByte, EndByte}` span. Private visibility is
not emitted in this predicate (it remains available on `rust_function/9`
and `rust_module/6`).

### Rust `calls/5` and `rust_call/5`

Rust contributes to `calls/5` for call expressions whose callee is a bare
identifier, a field expression, a scoped identifier, or a generic function
(turbofish) expression. `path(PathText, N)` records the atom-normalized
raw callee text even for an unqualified identifier; it deliberately does
not use `local/2`, because syntax alone does not establish that a `use`
binding or path resolves locally. `member(Receiver, Method, N)` records
the syntax-level receiver and method, including methods with turbofish
arguments. Unsupported callee node shapes (including closure expressions)
and macro invocations are currently skipped. Calls outside a function
body are skipped.

`rust_call(Id, CallerFunctionId, CallSpec, File, Line)` gives the call
site and enclosing `function_item` their respective parse-local byte-span
IDs. This preserves the relationship when same-named functions with the
same arity occur in different module/impl contexts, which the legacy
`calls/5` shape cannot express by itself. `Id` values are not persistent
across edits.

### `rust_macro(Id, Name, CallerFunctionId, File, Line)`

One fact per `macro_invocation` syntax node. `Id` is the invocation's
parse-local byte span. `Name` is the written macro identifier or scoped
path, as an atom. `CallerFunctionId` is the enclosing `function_item` span,
or `undefined` at module/file scope. This fact records the macro site only.
It does not parse token-tree contents, expand macros, resolve the macro, or
create `calls/5` facts for macro syntax.

## What's deliberately not here yet

- **YAML** — investigated, not vendored. Its grammar needs a real C++
  scanner; this project's build is pure C with no C++ toolchain wired
  in. See `docs/tree-sitter-erlang.md` §5.1.
- **Markdown links (`link/4`)** — needs the separate *inline* grammar
  plus a NIF function (`ts_parser_set_included_ranges`) not yet wrapped
  by `symbolic_ts`. See `docs/tree-sitter-markdown.md` §3.
- **Array-element recursion** for `config_value`/`config_section` — see
  above.
- **Module name tracking** for `defines`/`calls` — arity is now tracked
  on both `Function`/`Arity` and `Caller`/`CallerArity` (see `defines/5`
  and `calls/5` above); module name is not.

## References

- [`tree-sitter-erlang.md`](tree-sitter-erlang.md) — how each
  extractor is built, including §5.1/§5.2's per-language case studies
  and §6's pitfalls (the sibling-navigation `undefined` quirk, the
  `query_capture/2` duplication quirk).
- [`tree-sitter-markdown.md`](tree-sitter-markdown.md) — the Markdown
  grammar split and the deferred `link/4` work.
- [`prolog-store.md`](prolog-store.md) — where these facts live at
  runtime and on disk, not what they mean.
- [`agent-examples.md`](agent-examples.md) — narrative worked examples
  of an agent using several of these predicates together.
- [`lint-queries.md`](lint-queries.md) — a reusable rule library over
  `defines`/`calls`/`comment`/`doc`/`export`, including the two real
  quirks found by running it against this project's own `src/` and since
  fixed there: `-spec` type references polluting `calls/5` (now dropped by
  `call_site/2`), and exported API reading as dead code (now `export/4` →
  `entry_point/3`). The arity-conflation false positive that doc also used
  to describe is fixed now that `defines`/`doc` carry `Arity`.
- [`../readme.md`](../readme.md) — the CLI-level introduction to all of
  the above, with one real worked example per language.
