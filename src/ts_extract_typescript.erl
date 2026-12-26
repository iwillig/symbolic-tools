%%% Extract Prolog facts from one TypeScript source file via tree-sitter
%%% (symbolic_ts). See docs/tree-sitter-erlang.md §5.
%%%
%%% Same shape and same caveats as ts_extract_erlang: facts only,
%%% caller attribution via node_parent/1 walk-up rather than a combined
%%% query (query_capture/2's per-capture duplication quirk), dedupe via
%%% lists:usort/1.
%%%
%%%   defines(Function, Arity, Params, File, Line)
%%%   calls(Caller, CallerArity, local(Callee, ArgCount), File, Line)          — plain calls: bar(x)
%%%   calls(Caller, CallerArity, member(Object, Method, ArgCount), File, Line)  — method calls: obj.method(x)
%%%   calls(Caller, CallerArity, new(Constructor, ArgCount), File, Line)        — new X(...); bare-identifier
%%%                                                         constructors only, see new_calls/4
%%%   bare_new(Caller, CallerArity, Constructor, File, Line) — a `new X()` whose value is discarded
%%%                                                         outright (its own expression_statement)
%%%   import_decl(Module, File, Line)                    — an import_statement's raw module path
%%%   export_decl(Name, Kind, File, Line)                — Kind: named/default/wildcard; see exports/4
%%%   comment(File, Line, Text)                          — every comment, unconditionally
%%%   doc(Function, Arity, File, Line, Text)             — a comment run immediately
%%%                                                         preceding a function_declaration
%%%   doc_tag(Function, Arity, TagName, Type, Name, Description, File, Line)
%%%                                                       — one structured @-tag from a
%%%                                                         real `/** */` doc/5 comment,
%%%                                                         re-parsed via tree-sitter-jsdoc
%%%                                                         (symbolic_ts:tree_sitter_jsdoc/0);
%%%                                                         see ts_extract_jsdoc:tags/5
%%%   branch(Function, Arity, Kind, File, Line)          — a decision point (if/for/while/
%%%                                                         ternary/switch_case/catch/and/or)
%%%                                                         inside Function; see ?BRANCH_QUERIES
%%%                                                         and .symbolic/rules.pl's real_complexity/4
%%%   expr(Id, Function, Arity, Kind, File, Line)        — a binary/unary expression OR a call
%%%                                                         site, Id keyed on a byte span (see
%%%                                                         exprs/4 and call_arg_facts/6)
%%%   expr_operator(Id, Op)                              — that expression's operator, e.g.
%%%                                                         '==', '&&'; for Kind=call, Op is the
%%%                                                         SAME CallSpec term calls/5's own
%%%                                                         third field carries — local(F,ArgCount),
%%%                                                         member(Obj,M,ArgCount) or
%%%                                                         new(C,ArgCount) — not a new vocabulary
%%%   expr_operand(Id, Role, ChildId)                    — Role: left/right/operand for a
%%%                                                         binary/unary expr, or a 0-based
%%%                                                         argument index for a call
%%%   literal(Id, Function, Arity, LitKind, Value, File, Line, RawText) — a literal value: an
%%%                                                         operand of a binary/unary expr, OR a
%%%                                                         call argument. RawText is the whole
%%%                                                         literal's own verbatim source slice,
%%%                                                         captured before any parsing/unescaping
%%%   expr_ref(Id, Function, Arity, Name, File, Line)    — a bare identifier used as an operand
%%%                                                         or passed as a call argument
%%%
%%% Every calls/5 fact site (local, member, and new) ALSO gets a Kind=call
%%% expr/6 fact for its own call node plus one expr_operand/3 per
%%% argument, indexed 0.. — the same operand-walk machinery
%%% ?BINARY_EXPR_QUERY/?UNARY_EXPR_QUERY already use (see operand_facts/7),
%%% just with an integer Role instead of left/right. calls/5 alone only
%%% ever carries ArgCount, never argument VALUES; this is what lets a
%%% query recover, say, the literal path string a plain `fs.writeFileSync(
%%% path, "out.log")` call was made with. See call_arg_facts/6.
%%%   scope(ScopeId, Kind, ParentScopeId, File)          — Kind: function/block/module; see
%%%                                                         scope_facts/3
%%%   var_decl(Id, Name, Kind, ScopeId, File, Line)      — Kind: var/let/const/param/import (an
%%%                                                         import binding, scoped at module
%%%                                                         level — see imports/5)
%%%   var_ref(Id, Name, ScopeId, RefKind, File, Line)    — RefKind: read/write/read_write
%%%   resolves_to(RefId, DeclId)                         — DeclId is `undefined` if unresolved
%%%   var_decl_initialized(Id)                           — that var_decl has a "value" (initializer)
%%%   stmt_block(BlockId, Function, Arity, Kind, File, Line) — Kind: block/switch_case/
%%%                                                         switch_default; see stmt_blocks/4
%%%   stmt(Id, BlockId, Index, Kind, File, Line)         — a direct statement inside that
%%%                                                         block, in order; Kind is the raw
%%%                                                         node type (comments excluded)
%%%   last_switch_case(BlockId)                          — present only when no next
%%%                                                         case/default sibling exists
%%%   braceless_body(Function, Arity, Kind, File, Line)  — Kind: if/else/for/while whose
%%%                                                         body isn't a statement_block
%%%   return_stmt(Function, Arity, HasValue, File, Line) — HasValue: true/false
%%%   return_object_key(Function, Arity, Key, File, ReturnLine, KeyLine) — an object
%%%                                                         key structurally inside a
%%%                                                         valued return expression
%%%   async_function(Function, Arity, File, Line)       — a function declaration or
%%%                                                         variable-bound initializer
%%%                                                         with an `async` token child
%%   generator_function(Function, Arity, File, Line)   — a generator_function_declaration
%%                                                         (`function* foo(){}`); a
%%                                                         SEPARATE node type from
%%                                                         function_declaration, so it
%%                                                         also gets its own defines/5,
%%                                                         caller_info/2 and walk_scope/5
%%                                                         dispatch — see ?GENERATOR_DEF_QUERY
%%   await_expr(Function, Arity, File, Line)           — an await_expression, wherever
%%                                                         it occurs (not restricted to
%%                                                         async_function's own body — a
%%                                                         top-level `await` is its own bug)
%%   yield_expr(Function, Arity, File, Line)           — a yield_expression
%%%
%%% scope/var_decl/var_ref/resolves_to are TypeScript-only (Erlang's
%%% variable model — single-assignment, pattern-bound, no var/let/const
%%% distinction — needs its own separate design) and deliberately don't
%%% handle destructuring (`let {a,b} = x`) or for-in/for-of — see
%%% scope_facts/3's own doc comment for the full boundary.
%%%
%%% stmt_block/stmt/last_switch_case/braceless_body/return_stmt are also
%%% TypeScript-only (Erlang has no brace-optional if/for/while and no
%%% separate `return` statement at all — every rule on top of these is a
%%% JS/TS-specific concept). `stmt/6` deliberately excludes comment
%%% children — a comment is an ordinary named child of whatever block
%%% contains it (confirmed by this module's own comment-handling code
%%% below, which navigates comments via sibling traversal), so including
%%% one would make a trailing comment after a `return` look like
%%% unreachable code.
%%%
%%% Arity/ArgCount/Params come from a function's "parameters" field (or
%%% an arrow's bare "parameter") and a call's "arguments" field — same technique and
%%% same false-positive fix as ts_extract_erlang.erl's identical header
%%% note (query/2-vs-query/3-style ambiguity, and its CallerArity note
%%% for the query/1-calls-query/2 half of that same gap).
%%%
%%% Associating a comment with what it documents needs sibling
%%% navigation (node_next_sibling/1, node_prev_sibling/1), not the
%%% parent-walk used elsewhere — a comment is a *sibling* of the
%%% function_declaration it precedes, not a child of it (confirmed by
%%% parsing a sample and reading node_string/1's output). A JSDoc
%%% `/** ... */` block is one comment node; consecutive `//` lines would
%%% be separate sibling comment nodes forming a run, same as Erlang's
%%% `%%` lines — collect_run/3 below handles either shape.
%%%
%%% Confirmed by testing, not assumed: node_next_sibling/1 and
%%% node_prev_sibling/1 return the plain atom `undefined` when there's
%%% no such sibling — NOT a null resource checked via node_is_null/1,
%%% unlike node_parent/1. Calling node_is_null/1 on `undefined` raises
%%% badarg. See docs/tree-sitter-erlang.md §6.
-module(ts_extract_typescript).
-export([file/1, text/2]).
-import(ts_extract_text, [to_atom/1, to_text/1]).

-define(DEF_QUERY, <<"(function_declaration name: (identifier) @fun_name)">>).
%% `function* foo(){}` is a SEPARATE node type from `function_declaration`
%% (confirmed against tree-sitter-typescript's own node-types.json — it
%% has no "async"/"generator" flag field on function_declaration at all),
%% so a generator declaration needs its own query or ?DEF_QUERY silently
%% never sees it. `async function foo(){}` stays the same node type
%% (function_declaration) with "async" as a literal token child instead —
%% same "no addressable field, query the literal token" technique
%% ts_extract_erlang.erl's ?BINARY_OP_QUERIES already uses for its own
%% no-fields case.
-define(GENERATOR_DEF_QUERY, <<"(generator_function_declaration name: (identifier) @fun_name)">>).
-define(BOUND_FUNCTION_QUERY, <<
    "(variable_declarator name: (identifier) "
    "value: [(arrow_function) (function_expression)] @bound)">>).
-define(ASYNC_FUNCTION_QUERY, <<
    "(function_declaration \"async\") @f "
    "(variable_declarator name: (identifier) "
    "value: [(arrow_function \"async\") (function_expression \"async\")] @bound)">>).
-define(GENERATOR_FUNCTION_QUERY, <<"(generator_function_declaration) @f">>).
-define(AWAIT_QUERY, <<"(await_expression) @a">>).
-define(YIELD_QUERY, <<"(yield_expression) @y">>).
-define(LABELED_STMT_QUERY, <<"(labeled_statement label: (statement_identifier) @n) @l">>).
-define(BREAK_LABEL_QUERY, <<"(break_statement label: (statement_identifier) @n) @s">>).
-define(CONTINUE_LABEL_QUERY, <<"(continue_statement label: (statement_identifier) @n) @s">>).
-define(LOCAL_CALL_QUERY, <<"(call_expression function: (identifier) @callee)">>).
-define(MEMBER_CALL_QUERY, <<"(call_expression function: (member_expression object: (_) @obj property: (property_identifier) @prop))">>).
%% Every property access, called or not — calls/5's member(Obj,Method,_)
%% only ever fires when the member_expression is itself a call's own
%% "function" field (see ?MEMBER_CALL_QUERY above); a bare read like
%% `arguments.callee` or `Object.prototype` is invisible to that query
%% entirely. member_reads/4 below re-queries every member_expression and
%% filters OUT the ones ?MEMBER_CALL_QUERY already covers, rather than
%% widening that query itself — keeps calls/5's own "only calls" contract
%% untouched.
-define(MEMBER_EXPR_QUERY, <<"(member_expression object: (_) @obj property: (property_identifier) @prop) @m">>).
%% Object-literal keys — `{ reason: "expired" }` and `{ reason }` — as pair
%% or shorthand-property nodes. A returned object's field names live here,
%% NOT in expr_ref. return_object_key/6 adds the AST link to the enclosing
%% valued return when one exists; destructuring patterns are not captured.
-define(PAIR_KEY_QUERY, <<"(pair key: (property_identifier) @key) @p">>).
-define(SHORTHAND_KEY_QUERY, <<"(shorthand_property_identifier) @key">>).
-define(NEW_EXPR_QUERY, <<"(new_expression) @n">>).
-define(IMPORT_QUERY, <<"(import_statement) @i">>).
-define(EXPORT_QUERY, <<"(export_statement) @e">>).
-define(COMMENT_QUERY, <<"(comment) @c">>).
-define(TYPE_ANNOTATION_QUERY, <<"(type_annotation) @t">>).
-define(TYPE_ALIAS_QUERY, <<"(type_alias_declaration) @t">>).
-define(INTERFACE_QUERY, <<"(interface_declaration) @t">>).
-define(TYPE_PARAMETER_QUERY, <<"(type_parameter) @t">>).
-define(AS_EXPRESSION_QUERY, <<"(as_expression) @t">>).
-define(TYPE_ASSERTION_QUERY, <<"(type_assertion) @t">>).
-define(SATISFIES_EXPRESSION_QUERY, <<"(satisfies_expression) @t">>).

%% Statement/block structure: one query per block-shaped construct —
%% a real {} block, or a switch_case/switch_default, which have no
%% wrapping block node at all and need their own query (see
%% stmt_blocks/4's own doc comment).
-define(STMT_BLOCK_QUERIES, [
    {block, <<"(statement_block) @b">>},
    {switch_case, <<"(switch_case) @b">>},
    {switch_default, <<"(switch_default) @b">>}
]).

-define(RETURN_STMT_QUERY, <<"(return_statement) @r">>).

%% One query per decision-point construct, for real (McCabe-style)
%% complexity instead of the fan_out/3-based proxy too_complex/3 uses —
%% each `{Kind, Query}` becomes one branch/5 fact per match, attributed
%% to its enclosing function the same way a call site is. `if_statement`
%% alone covers `else if` too: tree-sitter nests it as another
%% if_statement inside an else_clause, so a plain trailing `else` (no
%% condition of its own) correctly adds nothing. `switch_case`, not
%% `switch_default`, for the same "a fallback isn't a decision" reason.
%% `operator: "&&"`/`"||"` are addressable fields on binary_expression —
%% confirmed empirically, isolates them from every other binary_expression
%% (`+`, `>`, ...) without a separate node type to query on.
-define(BRANCH_QUERIES, [
    {'if', <<"(if_statement) @b">>},
    {'for', <<"(for_statement) @b">>},
    {'while', <<"(while_statement) @b">>},
    {ternary, <<"(ternary_expression) @b">>},
    {switch_case, <<"(switch_case) @b">>},
    {'catch', <<"(catch_clause) @b">>},
    {'and', <<"(binary_expression operator: \"&&\") @b">>},
    {'or', <<"(binary_expression operator: \"||\") @b">>}
]).

-define(BINARY_EXPR_QUERY, <<"(binary_expression) @b">>).
-define(UNARY_EXPR_QUERY, <<"(unary_expression) @b">>).
%% The comma operator: `a, b, c` — an n-ary node (no left/right/operand
%% fields at all, confirmed against tree-sitter-typescript's own
%% node-types.json: just repeated anonymous "expression" children), so it
%% needs its own Kind rather than fitting binary/unary's two-operand
%% shape — operands are positional (0-based), same technique
%% call_arg_facts/6 already uses for call arguments.
-define(SEQUENCE_EXPR_QUERY, <<"(sequence_expression) @s">>).

-spec file(file:filename()) -> [tuple()].
file(Path) ->
    {ok, Bin} = file:read_file(Path),
    %% Pass the binary straight through — see ts_extract_erlang:file/1's
    %% identical comment; symbolic_ts:node_text/2's own comment has the
    %% full story (a plain-list slice measured at effectively all of a
    %% large file's parse time under fprof).
    text(Path, Bin).

%% Same extraction as file/1, but against an already-in-memory source
%% (binary or list — see below) rather than a file on disk — used by
%% ts_extract_markdown to run this extractor against a fenced code
%% block's contents, with `Path` set to the enclosing Markdown file (not
%% a real .ts file).
-spec text(file:filename(), string() | binary()) -> [tuple()].
text(Path, Src0) ->
    {ok, Parser} = symbolic_ts:parser_new(),
    {ok, Lang} = language_for(Path),
    true = symbolic_ts:parser_set_language(Parser, Lang),
    %% parser_parse_string's NIF takes a binary — the source's actual UTF-8
    %% bytes, handed straight to tree-sitter (the old C NIF took a char list
    %% it decoded Latin-1, which silently truncated codepoints > 255). List
    %% input is still accepted here: ts_extract_markdown forwards
    %% node_text/2 output (a list) from fenced code blocks into this
    %% function.
    Src = case Src0 of
        B when is_binary(B) -> B;
        L when is_list(L) -> list_to_binary(L)
    end,
    Tree = symbolic_ts:parser_parse_string(Parser, Src),
    Root = symbolic_ts:tree_root_node(Tree),
    PathAtom = list_to_atom(Path),
    Facts =
        defines(Lang, Root, Src, PathAtom) ++
        function_decl_facts(Lang, Root, Src, PathAtom) ++
        bound_function_facts(Lang, Root, Src, PathAtom) ++
        local_calls(Lang, Root, Src, PathAtom) ++
        member_calls(Lang, Root, Src, PathAtom) ++
        new_calls(Lang, Root, Src, PathAtom) ++
        comments(Lang, Root, Src, PathAtom) ++
        docs(Lang, Root, Src, PathAtom) ++
        branches(Lang, Root, Src, PathAtom) ++
        exprs(Lang, Root, Src, PathAtom) ++
        exports(Lang, Root, Src, PathAtom) ++
        scope_facts(Lang, Root, Src, PathAtom) ++
        stmt_blocks(Lang, Root, Src, PathAtom) ++
        braceless_bodies(Lang, Root, Src, PathAtom) ++
        return_stmts(Lang, Root, Src, PathAtom) ++
        generator_defines(Lang, Root, Src, PathAtom) ++
        async_functions(Lang, Root, Src, PathAtom) ++
        generator_functions(Lang, Root, Src, PathAtom) ++
        await_exprs(Lang, Root, Src, PathAtom) ++
        yield_exprs(Lang, Root, Src, PathAtom) ++
        member_reads(Lang, Root, Src, PathAtom) ++
        object_keys(Lang, Root, Src, PathAtom) ++
        return_object_keys(Lang, Root, Src, PathAtom) ++
        label_stmts(Lang, Root, Src, PathAtom) ++
        label_refs(Lang, Root, Src, PathAtom) ++
        type_syntax_facts(Lang, Root, Src, PathAtom),
    lists:usort(Facts).

language_for(Path) ->
    case filename:extension(Path) of
        ".tsx" -> symbolic_ts:tree_sitter_tsx();
        _ -> symbolic_ts:tree_sitter_typescript()
    end.

defines(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?DEF_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    lists:usort([
        define_fact(N, Src, PathAtom)
     || {"fun_name", N} <- Caps
    ]).

define_fact(NameNode, Src, PathAtom) ->
    Decl = symbolic_ts:node_parent(NameNode),
    {Arity, Params} = args_shape(Decl, <<"parameters">>, Src),
    {defines, to_atom(symbolic_ts:node_text(NameNode, Src)), Arity, Params,
     PathAtom, line(NameNode)}.

%% `function* foo(){}` is a distinct node type (generator_function_declaration)
%% that ?DEF_QUERY never matches — see ?GENERATOR_DEF_QUERY's own doc
%% comment above. Same define_fact/3 shape, so a generator declaration
%% still gets an ordinary defines/5 fact like any other function.
generator_defines(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?GENERATOR_DEF_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    lists:usort([
        define_fact(N, Src, PathAtom)
     || {"fun_name", N} <- Caps
    ]).

%% Common declaration view of function declarations. Variable-bound
%% initializers emit both declaration views in bound_function_facts/4.
function_decl_facts(Lang, Root, Src, PathAtom) ->
    Queries = [
        {<<"(function_declaration) @f">>, function},
        {<<"(generator_function_declaration) @f">>, generator_function}
    ],
    lists:flatmap(
        fun({Query, Kind}) ->
            {Q, _, _} = symbolic_ts:query_new(Lang, Query),
            Caps = symbolic_ts:query_capture(Root, Q),
            [function_decl_fact(Node, Kind, Src, PathAtom) || {"f", Node} <- Caps]
        end, Queries).

function_decl_fact(Node, Kind, Src, PathAtom) ->
    NameNode = symbolic_ts:node_child_by_field_name(Node, <<"name">>),
    ParamsNode = symbolic_ts:node_child_by_field_name(Node, <<"parameters">>),
    {function_decl, node_id(PathAtom, Node), typescript,
     to_atom(symbolic_ts:node_text(NameNode, Src)),
     parameter_arity(ParamsNode), Kind, PathAtom, line(Node)}.

bound_function_facts(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?BOUND_FUNCTION_QUERY),
    lists:append([
        [{defines, Name, Arity, Params, PathAtom, Line},
         {function_decl, node_id(PathAtom, Node), typescript,
          Name, Arity, bound_function_kind(Node), PathAtom, Line}]
     || {"bound", Node} <- symbolic_ts:query_capture(Root, Q),
        {ok, Name, Arity, Params, Line} <- [bound_function(Node, Src)]
    ]).

bound_function_kind(Node) ->
    case symbolic_ts:node_type(Node) of
        "arrow_function" -> arrow_function;
        "function_expression" -> function_expression
    end.

%% The binding owns the name and line; the initializer owns the parameters.
%% In particular, a function expression's optional inner name isn't the binding.
bound_function(Node, Src) ->
    Parent = symbolic_ts:node_parent(Node),
    case symbolic_ts:node_type(Parent) of
        "variable_declarator" ->
            case bound_name_node(Node, Parent) of
                {ok, NameNode} ->
                    case function_params(Node, Src) of
                        {Arity, Params} ->
                            Name = to_atom(symbolic_ts:node_text(NameNode, Src)),
                            {ok, Name, Arity, Params, line(NameNode)};
                        undefined -> false
                    end;
                false -> false
            end;
        _ -> false
    end.

bound_name_node(Node, Declarator) ->
    Name = symbolic_ts:node_child_by_field_name(Declarator, <<"name">>),
    Value = symbolic_ts:node_child_by_field_name(Declarator, <<"value">>),
    case symbolic_ts:node_type(Name) =:= "identifier"
            andalso not symbolic_ts:node_is_null(Value)
            andalso same_node(Node, Value) of
        true -> {ok, Name};
        false -> false
    end.

function_params(Node, Src) ->
    Params = symbolic_ts:node_child_by_field_name(Node, <<"parameters">>),
    case symbolic_ts:node_is_null(Params) of
        false ->
            {parameter_arity(Params),
             to_text(symbolic_ts:node_text(Params, Src))};
        true ->
            Bare = symbolic_ts:node_child_by_field_name(Node, <<"parameter">>),
            case symbolic_ts:node_type(Bare) of
                "identifier" -> {1, to_text(symbolic_ts:node_text(Bare, Src))};
                _ -> undefined
            end
    end.

%% Source-level TypeScript type syntax. These facts preserve the exact
%% written type expression and byte span; they do not claim checker-resolved
%% or inferred types. Owner names are binaries to avoid interning arbitrary
%% source text as atoms. See docs/prolog-schema.md for the fact contract.
type_syntax_facts(Lang, Root, Src, PathAtom) ->
    type_annotations(Lang, Root, Src, PathAtom) ++
    type_aliases(Lang, Root, Src, PathAtom) ++
    interfaces(Lang, Root, Src, PathAtom) ++
    type_parameter_constraints(Lang, Root, Src, PathAtom) ++
    type_expressions(Lang, Root, Src, PathAtom, ?AS_EXPRESSION_QUERY, assertion) ++
    type_assertion_facts(Lang, Root, Src, PathAtom) ++
    type_expressions(Lang, Root, Src, PathAtom, ?SATISFIES_EXPRESSION_QUERY, satisfies).

type_assertion_facts(Lang, Root, Src, PathAtom) ->
    case filename:extension(atom_to_list(PathAtom)) of
        ".tsx" -> [];
        _ -> type_expressions(Lang, Root, Src, PathAtom, ?TYPE_ASSERTION_QUERY, assertion)
    end.

type_annotations(Lang, Root, Src, PathAtom) ->
    Nodes = captures(Lang, Root, ?TYPE_ANNOTATION_QUERY, "t"),
    lists:filtermap(fun(Node) -> type_annotation_fact(Node, Src, PathAtom) end, Nodes).

type_annotation_fact(Node, Src, PathAtom) ->
    Parent = symbolic_ts:node_parent(Node),
    TypeNode = first_named_child(Node),
    case {type_annotation_owner(Parent, Src), node_missing(TypeNode)} of
        {skip, _} -> false;
        {_, true} -> false;
        {{SubjectKind, SubjectName, Role}, false} ->
            {true, type_syntax_fact(PathAtom, SubjectKind, SubjectName, Role, TypeNode, Src)}
    end.

type_annotation_owner(Parent, Src) ->
    case symbolic_ts:node_type(Parent) of
        "required_parameter" -> parameter_owner(Parent, Src);
        "optional_parameter" -> parameter_owner(Parent, Src);
        "function_declaration" -> named_owner(function, return_type, Parent, Src);
        "generator_function_declaration" -> named_owner(function, return_type, Parent, Src);
        "method_definition" -> named_owner(method, return_type, Parent, Src);
        "method_signature" -> named_owner(method, return_type, Parent, Src);
        "function_signature" -> named_owner(function, return_type, Parent, Src);
        "arrow_function" -> {function, undefined, return_type};
        "variable_declarator" -> named_owner(variable, annotation, Parent, Src);
        "property_signature" -> named_owner(property, annotation, Parent, Src);
        "public_field_definition" -> named_owner(property, annotation, Parent, Src);
        _ -> skip
    end.

parameter_owner(Parent, Src) ->
    NameNode = first_named_child(Parent),
    case node_missing(NameNode) of
        true -> {parameter, undefined, annotation};
        false -> {parameter, to_text(symbolic_ts:node_text(NameNode, Src)), annotation}
    end.

named_owner(Kind, Role, Node, Src) ->
    NameNode = symbolic_ts:node_child_by_field_name(Node, <<"name">>),
    Name = case node_missing(NameNode) of
        true -> undefined;
        false -> to_text(symbolic_ts:node_text(NameNode, Src))
    end,
    {Kind, Name, Role}.

type_aliases(Lang, Root, Src, PathAtom) ->
    Nodes = captures(Lang, Root, ?TYPE_ALIAS_QUERY, "t"),
    lists:filtermap(fun(Node) ->
        NameNode = symbolic_ts:node_named_child(Node, 0),
        TypeNode = symbolic_ts:node_named_child(Node, 1),
        case node_missing(TypeNode) of
            true -> false;
            false -> {true, type_syntax_fact(PathAtom, type_alias,
                to_text(symbolic_ts:node_text(NameNode, Src)), definition, TypeNode, Src)}
        end
    end, Nodes).

interfaces(Lang, Root, Src, PathAtom) ->
    Nodes = captures(Lang, Root, ?INTERFACE_QUERY, "t"),
    lists:filtermap(fun(Node) ->
        NameNode = symbolic_ts:node_child_by_field_name(Node, <<"name">>),
        BodyNode = symbolic_ts:node_child_by_field_name(Node, <<"body">>),
        case node_missing(BodyNode) of
            true -> false;
            false -> {true, type_syntax_fact(PathAtom, interface,
                to_text(symbolic_ts:node_text(NameNode, Src)), body, BodyNode, Src)}
        end
    end, Nodes).

type_parameter_constraints(Lang, Root, Src, PathAtom) ->
    Nodes = captures(Lang, Root, ?TYPE_PARAMETER_QUERY, "t"),
    lists:filtermap(fun(Node) ->
        NameNode = symbolic_ts:node_named_child(Node, 0),
        Constraint = symbolic_ts:node_child_by_field_name(Node, <<"constraint">>),
        TypeNode = last_named_child(Constraint),
        case node_missing(TypeNode) of
            true -> false;
            false -> {true, type_syntax_fact(PathAtom, type_parameter,
                to_text(symbolic_ts:node_text(NameNode, Src)), constraint, TypeNode, Src)}
        end
    end, Nodes).

type_expressions(Lang, Root, Src, PathAtom, Query, Role) ->
    Nodes = captures(Lang, Root, Query, "t"),
    lists:filtermap(fun(Node) ->
        TypeNode = symbolic_ts:node_named_child(Node, 1),
        case node_missing(TypeNode) of
            true -> false;
            false -> {true, type_syntax_fact(PathAtom, expression, undefined,
                                             Role, TypeNode, Src)}
        end
    end, Nodes).

type_syntax_fact(Path, SubjectKind, SubjectName, Role, TypeNode, Src) ->
    {ts_syntax_type, Path, SubjectKind, SubjectName, Role,
     to_text(symbolic_ts:node_text(TypeNode, Src)),
     symbolic_ts:node_start_byte(TypeNode), symbolic_ts:node_end_byte(TypeNode),
     line(TypeNode)}.

captures(Lang, Root, Query, CaptureName) ->
    case symbolic_ts:query_new(Lang, Query) of
        {undefined, _, _} -> [];
        {Q, _, _} ->
            lists:usort([Node || {Name, Node} <- symbolic_ts:query_capture(Root, Q),
                                 Name =:= CaptureName])
    end.

first_named_child(Node) ->
    case symbolic_ts:node_named_child_count(Node) of
        0 -> undefined;
        _ -> symbolic_ts:node_named_child(Node, 0)
    end.

last_named_child(Node) ->
    case node_missing(Node) of
        true -> undefined;
        false ->
            case symbolic_ts:node_named_child_count(Node) of
                0 -> undefined;
                Count -> symbolic_ts:node_named_child(Node, Count - 1)
            end
    end.

node_missing(undefined) -> true;
node_missing(Node) -> symbolic_ts:node_is_null(Node).

%% async_function/4: an `async` token on a declaration or direct initializer.
async_functions(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?ASYNC_FUNCTION_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    [function_marker_fact(async_function, N, Src, PathAtom) || {"f", N} <- Caps] ++
    [{async_function, Name, Arity, PathAtom, Line}
     || {"bound", Node} <- Caps,
        {ok, Name, Arity, _, Line} <- [bound_function(Node, Src)]].

%% generator_function/4: same idea, for generator_function_declaration —
%% every match of ?GENERATOR_DEF_QUERY's own node, tagged instead of named.
generator_functions(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?GENERATOR_FUNCTION_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    lists:usort([
        function_marker_fact(generator_function, N, Src, PathAtom)
     || {"f", N} <- Caps
    ]).

function_marker_fact(FactName, DeclNode, Src, PathAtom) ->
    NameNode = symbolic_ts:node_child_by_field_name(DeclNode, <<"name">>),
    {Arity, _Params} = args_shape(DeclNode, <<"parameters">>, Src),
    {FactName, to_atom(symbolic_ts:node_text(NameNode, Src)), Arity, PathAtom, line(DeclNode)}.

%% await_expr/4 + yield_expr/4: attributed via caller_info/2's own walk-up
%% (now generator_function_declaration-aware, see caller_info/2 below) —
%% same shape as return_stmt/5 minus HasValue, no operand content needed.
await_exprs(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?AWAIT_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"a", N} <- Caps]),
    lists:map(fun(N) -> keyword_expr_fact(await_expr, N, Src, PathAtom) end, Nodes).

yield_exprs(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?YIELD_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"y", N} <- Caps]),
    lists:map(fun(N) -> keyword_expr_fact(yield_expr, N, Src, PathAtom) end, Nodes).

keyword_expr_fact(FactName, N, Src, PathAtom) ->
    {Caller, CallerArity} = caller_info(N, Src),
    {FactName, Caller, CallerArity, PathAtom, line(N)}.

%% Tree-sitter includes comments among the named children of formal_parameters.
parameter_arity(Params) ->
    length([I || I <- lists:seq(0, symbolic_ts:node_named_child_count(Params) - 1),
                 symbolic_ts:node_type(symbolic_ts:node_named_child(Params, I)) =/= "comment"]).

args_shape(Node, <<"parameters">>, Src) ->
    function_params(Node, Src);
args_shape(Node, FieldName, Src) ->
    ArgsNode = symbolic_ts:node_child_by_field_name(Node, FieldName),
    {symbolic_ts:node_named_child_count(ArgsNode),
     to_text(symbolic_ts:node_text(ArgsNode, Src))}.

%% Give a call-shaped node (call_expression via local/member, or
%% new_expression) the same Id-keyed expr/expr_operator/expr_operand
%% treatment binary_expr_facts/3 and unary_expr_facts/3 already give a
%% comparison — Id is the call node's own byte span. expr_operator's Op
%% is the EXACT SAME CallSpec term calls/5's own third field carries
%% (local(F,ArgCount)/member(Obj,M,ArgCount)/new(C,ArgCount)), not a new
%% vocabulary — see ts_extract_erlang.erl's identical design for its own
%% local/remote CallSpec shapes. `new Foo` (no parens) has a NULL
%% "arguments" field — same segfault risk new_expr_arg_count/1 already
%% guards against (node_named_child_count/1 on a null node crashes the
%% whole BEAM) — so this checks node_is_null/1 first and emits nothing
%% for it: an absent arg list has no arguments to walk.
call_arg_facts(CallNode, CallSpec, Caller, CallerArity, Src, PathAtom) ->
    ArgsNode = symbolic_ts:node_child_by_field_name(CallNode, <<"arguments">>),
    case symbolic_ts:node_is_null(ArgsNode) of
        true ->
            [];
        false ->
            Id = node_id(PathAtom, CallNode),
            N = symbolic_ts:node_named_child_count(ArgsNode),
            ExprFact = {expr, Id, Caller, CallerArity, call, PathAtom, line(CallNode)},
            OpFact = {expr_operator, Id, CallSpec},
            ArgFacts = lists:flatmap(
                fun(I) ->
                    ArgNode = symbolic_ts:node_named_child(ArgsNode, I),
                    operand_facts(Id, I, ArgNode, Caller, CallerArity, Src, PathAtom)
                end, lists:seq(0, N - 1)),
            [ExprFact, OpFact | ArgFacts]
    end.

local_calls(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?LOCAL_CALL_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    lists:usort(lists:flatmap(
        fun(N) -> local_call_facts(N, Src, PathAtom) end,
        [N || {"callee", N} <- Caps])).

local_call_facts(N, Src, PathAtom) ->
    CallNode = symbolic_ts:node_parent(N),
    {ArgCount, _Params} = args_shape(CallNode, <<"arguments">>, Src),
    {Caller, CallerArity} = caller_info(N, Src),
    CallSpec = {local, to_atom(symbolic_ts:node_text(N, Src)), ArgCount},
    [{calls, Caller, CallerArity, CallSpec, PathAtom, line(N)}
     | call_arg_facts(CallNode, CallSpec, Caller, CallerArity, Src, PathAtom)].

%% Query returns each match's two captures (@obj, @prop) as separate
%% entries, not paired — find each unique property_identifier's own
%% call_expression ancestor and re-derive the object from there, rather
%% than trying to zip the flat capture list (unreliable given the
%% per-capture duplication quirk noted above).
member_calls(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?MEMBER_CALL_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    PropNodes = lists:usort([N || {"prop", N} <- Caps]),
    lists:usort(lists:flatmap(fun(N) -> member_call_facts(N, Src, PathAtom) end, PropNodes)).

member_call_facts(PropNode, Src, PathAtom) ->
    MemberNode = symbolic_ts:node_parent(PropNode),
    ObjNode = symbolic_ts:node_child_by_field_name(MemberNode, <<"object">>),
    CallNode = symbolic_ts:node_parent(MemberNode),
    {ArgCount, _Params} = args_shape(CallNode, <<"arguments">>, Src),
    {Caller, CallerArity} = caller_info(CallNode, Src),
    CallSpec = {member, to_atom(symbolic_ts:node_text(ObjNode, Src)),
        to_atom(symbolic_ts:node_text(PropNode, Src)), ArgCount},
    [{calls, Caller, CallerArity, CallSpec, PathAtom, line(PropNode)}
     | call_arg_facts(CallNode, CallSpec, Caller, CallerArity, Src, PathAtom)].

%% member_read/6: a property access that ISN'T a call — see
%% ?MEMBER_EXPR_QUERY's own doc comment. Filters out every match whose
%% immediate parent is a call_expression with THIS SAME node as its own
%% "function" field (a real call, already a calls/5 fact); everything
%% else — `arguments.callee`, `x.__proto__`, an access later used as a
%% call's ARGUMENT rather than its target, etc. — is a genuine read.
member_reads(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?MEMBER_EXPR_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"m", N} <- Caps]),
    lists:filtermap(fun(N) -> member_read_fact(N, Src, PathAtom) end, Nodes).

member_read_fact(MemberNode, Src, PathAtom) ->
    case is_call_target(MemberNode) of
        true -> false;
        false ->
            ObjNode = symbolic_ts:node_child_by_field_name(MemberNode, <<"object">>),
            PropNode = symbolic_ts:node_child_by_field_name(MemberNode, <<"property">>),
            {Caller, CallerArity} = caller_info(MemberNode, Src),
            {true, {member_read, Caller, CallerArity,
                to_atom(symbolic_ts:node_text(ObjNode, Src)),
                to_atom(symbolic_ts:node_text(PropNode, Src)), PathAtom, line(MemberNode)}}
    end.

%% Object-literal pairs and shorthand properties share the same fact shape.
object_key_nodes(Lang, Root) ->
    lists:usort(query_key_nodes(Lang, Root, ?PAIR_KEY_QUERY) ++
                query_key_nodes(Lang, Root, ?SHORTHAND_KEY_QUERY)).

query_key_nodes(Lang, Root, QueryText) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, QueryText),
    [Node || {"key", Node} <- symbolic_ts:query_capture(Root, Q)].

%% object_key/5: the key name of every object-literal pair or shorthand
%% property. Shorthand destructuring uses a different node type and is excluded.
object_keys(Lang, Root, Src, PathAtom) ->
    Nodes = object_key_nodes(Lang, Root),
    [begin
         {Caller, CallerArity} = caller_info(Node, Src),
         {object_key, Caller, CallerArity,
             to_atom(symbolic_ts:node_text(Node, Src)), PathAtom, line(Node)}
     end || Node <- Nodes].

%% A returned object's key can be several lines below its return statement.
%% Record the AST relationship rather than joining all function mentions to a
%% return (which would pull in unrelated diagnostics later in the function).
%% Anonymous nested functions keep their own returns; they must not inherit
%% the enclosing named function's identity for this relation.
return_object_keys(Lang, Root, Src, PathAtom) ->
    Nodes = object_key_nodes(Lang, Root),
    lists:flatmap(fun(Node) ->
        return_object_key_fact(Node, Src, PathAtom)
    end, Nodes).

return_object_key_fact(Node, Src, PathAtom) ->
    case enclosing_return_statement(Node) of
        undefined -> [];
        ReturnNode ->
            {Caller, CallerArity} = caller_info(Node, Src),
            case return_function_owner(ReturnNode, Src) of
                {Caller, CallerArity} ->
                    [{return_object_key, Caller, CallerArity,
                      to_atom(symbolic_ts:node_text(Node, Src)), PathAtom,
                      line(ReturnNode), line(Node)}];
                _ -> []
            end
    end.

return_function_owner(Node, Src) ->
    Parent = symbolic_ts:node_parent(Node),
    case symbolic_ts:node_is_null(Parent) of
        true -> undefined;
        false ->
            case symbolic_ts:node_type(Parent) of
                "function_declaration" -> caller_info(Parent, Src);
                "generator_function_declaration" -> caller_info(Parent, Src);
                "arrow_function" -> initializer_owner(Parent, Src, arrow_function);
                "function_expression" -> initializer_owner(Parent, Src, function_expression);
                "method_definition" -> undefined;
                _ -> return_function_owner(Parent, Src)
            end
    end.

enclosing_return_statement(Node) ->
    Parent = symbolic_ts:node_parent(Node),
    case symbolic_ts:node_is_null(Parent) of
        true -> undefined;
        false ->
            case symbolic_ts:node_type(Parent) of
                "return_statement" -> Parent;
                "function_declaration" -> undefined;
                "function_expression" -> undefined;
                "arrow_function" -> undefined;
                "generator_function_declaration" -> undefined;
                _ -> enclosing_return_statement(Parent)
            end
    end.

is_call_target(MemberNode) ->
    Parent = symbolic_ts:node_parent(MemberNode),
    case symbolic_ts:node_is_null(Parent) of
        true -> false;
        false ->
            case symbolic_ts:node_type(Parent) of
                "call_expression" ->
                    FnField = symbolic_ts:node_child_by_field_name(Parent, <<"function">>),
                    same_node(FnField, MemberNode);
                _ -> false
            end
    end.

%% Node identity by byte span — no direct equality op on a tree-sitter
%% node reference otherwise, same technique block_stmt_facts/4 already
%% uses (via node_id/2) to compare a switch_case's own value node.
same_node(A, B) ->
    symbolic_ts:node_start_byte(A) =:= symbolic_ts:node_start_byte(B)
        andalso symbolic_ts:node_end_byte(A) =:= symbolic_ts:node_end_byte(B).

%% label_stmt/5 + label_ref/6: `label: for(...) {...}` and the
%% `break label;`/`continue label;` that target it. Both "label" fields
%% are addressable (statement_identifier), same discipline as every other
%% field lookup in this module. Attributed via caller_info/2, same as
%% every other function-scoped fact family here.
label_stmts(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?LABELED_STMT_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"n", N} <- Caps]),
    lists:map(fun(N) -> label_decl_fact(N, Src, PathAtom) end, Nodes).

label_decl_fact(NameNode, Src, PathAtom) ->
    LabeledStmt = symbolic_ts:node_parent(NameNode),
    {Caller, CallerArity} = caller_info(LabeledStmt, Src),
    {label_stmt, Caller, CallerArity, to_atom(symbolic_ts:node_text(NameNode, Src)),
     PathAtom, line(LabeledStmt)}.

label_refs(Lang, Root, Src, PathAtom) ->
    label_ref_kind(Lang, Root, Src, PathAtom, break, ?BREAK_LABEL_QUERY)
        ++ label_ref_kind(Lang, Root, Src, PathAtom, 'continue', ?CONTINUE_LABEL_QUERY).

label_ref_kind(Lang, Root, Src, PathAtom, Kind, Query) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, Query),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"n", N} <- Caps]),
    lists:map(fun(N) -> label_ref_fact(N, Src, PathAtom, Kind) end, Nodes).

label_ref_fact(NameNode, Src, PathAtom, Kind) ->
    Stmt = symbolic_ts:node_parent(NameNode),
    {Caller, CallerArity} = caller_info(Stmt, Src),
    {label_ref, Caller, CallerArity, to_atom(symbolic_ts:node_text(NameNode, Src)),
     Kind, PathAtom, line(Stmt)}.

%% `new X(...)` — modeled as one more calls/5 CallSpec shape
%% (new(Constructor, ArgCount)), not a separate fact family: it's
%% conceptually a call, just spelled with `new`, the same way a
%% language-specific CallSpec already varies (local/member/remote) —
%% see this module's own header. Only a bare-identifier constructor is
%% tracked (`new foo.Bar()`'s qualified constructor is skipped, not
%% mis-tracked, same policy as every other "skip the complex case"
%% choice in this schema).
%%
%% `new Baz` (no parens at all — real, legal TS/JS) has a NULL
%% "arguments" field — confirmed the hard way: calling
%% node_named_child_count/1 on a null node segfaults the whole BEAM
%% (not a catchable Erlang error), so this checks node_is_null/1 first
%% and treats the paren-less form as ArgCount 0, same as `new Baz()`.
new_calls(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?NEW_EXPR_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"n", N} <- Caps]),
    lists:flatmap(fun(N) -> new_call_facts(N, Src, PathAtom) end, Nodes).

new_call_facts(N, Src, PathAtom) ->
    ConsNode = symbolic_ts:node_child_by_field_name(N, <<"constructor">>),
    case symbolic_ts:node_type(ConsNode) of
        "identifier" ->
            Constructor = to_atom(symbolic_ts:node_text(ConsNode, Src)),
            ArgCount = new_expr_arg_count(N),
            {Caller, CallerArity} = caller_info(N, Src),
            CallSpec = {new, Constructor, ArgCount},
            CallFact = {calls, Caller, CallerArity, CallSpec, PathAtom, line(N)},
            [CallFact | bare_new_fact(N, Caller, CallerArity, Constructor, PathAtom)]
                ++ call_arg_facts(N, CallSpec, Caller, CallerArity, Src, PathAtom);
        _ ->
            []
    end.

new_expr_arg_count(N) ->
    Args = symbolic_ts:node_child_by_field_name(N, <<"arguments">>),
    case symbolic_ts:node_is_null(Args) of
        true -> 0;
        false -> symbolic_ts:node_named_child_count(Args)
    end.

%% bare_new/5: only when a `new X()`'s constructed value is discarded
%% outright — its immediate parent is an expression_statement, e.g.
%% `new Logger();` as its own statement, not `const x = new Logger();`
%% or `if (new Foo())`. Powers no_new/4 specifically; every other
%% new-expression rule just needs calls/5's new(...) shape above.
bare_new_fact(N, Caller, CallerArity, Constructor, PathAtom) ->
    case symbolic_ts:node_type(symbolic_ts:node_parent(N)) of
        "expression_statement" -> [{bare_new, Caller, CallerArity, Constructor, PathAtom, line(N)}];
        _ -> []
    end.

%% import_decl/4 (the raw module path, for no-duplicate-imports/
%% no-restricted-imports) plus one var_decl/6 (Kind='import') per
%% binding actually introduced — reusing the existing fact shape rather
%% than a parallel one, see scope_facts/4's own doc comment.
imports(Lang, Root, Src, PathAtom, ModuleScope) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?IMPORT_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"i", N} <- Caps]),
    lists:flatmap(fun(N) -> import_facts(N, Src, PathAtom, ModuleScope) end, Nodes).

import_facts(N, Src, PathAtom, ModuleScope) ->
    SourceNode = symbolic_ts:node_child_by_field_name(N, <<"source">>),
    Module = to_atom(string_fragment_text(SourceNode, Src)),
    DeclFact = {import_decl, Module, PathAtom, line(N)},
    [DeclFact | import_bindings(N, Src, PathAtom, ModuleScope)].

%% import_statement's own named children besides "source": either
%% none at all (a side-effect-only `import "./x";`) or exactly one
%% import_clause — confirmed empirically, the clause (when present) is
%% always the first named child, "source" always the last.
import_bindings(N, Src, PathAtom, ModuleScope) ->
    case symbolic_ts:node_named_child_count(N) of
        2 -> import_clause_bindings(symbolic_ts:node_named_child(N, 0), Src, PathAtom, ModuleScope);
        _ -> []
    end.

%% A clause can hold more than one part at once (`import Foo, { a, b }
%% from "./x"` is valid) — walk every named child, not just the first.
import_clause_bindings(ClauseNode, Src, PathAtom, ModuleScope) ->
    N = symbolic_ts:node_named_child_count(ClauseNode),
    lists:flatmap(
        fun(I) -> import_clause_part(symbolic_ts:node_named_child(ClauseNode, I), Src, PathAtom, ModuleScope) end,
        lists:seq(0, N - 1)).

import_clause_part(Node, Src, PathAtom, ModuleScope) ->
    case symbolic_ts:node_type(Node) of
        "identifier" ->
            [import_binding_fact(Node, Src, PathAtom, ModuleScope)];
        "namespace_import" ->
            [import_binding_fact(symbolic_ts:node_named_child(Node, 0), Src, PathAtom, ModuleScope)];
        "named_imports" ->
            N = symbolic_ts:node_named_child_count(Node),
            lists:flatmap(
                fun(I) -> import_specifier_binding(symbolic_ts:node_named_child(Node, I), Src, PathAtom, ModuleScope) end,
                lists:seq(0, N - 1));
        _ -> []
    end.

%% import_specifier: one child (`{a}` — local name only) or two
%% (`{b as c}` — original, then alias). Either way the LAST child is
%% the real local binding this file uses (the alias, if one exists).
import_specifier_binding(SpecNode, Src, PathAtom, ModuleScope) ->
    case symbolic_ts:node_type(SpecNode) of
        "import_specifier" ->
            N = symbolic_ts:node_named_child_count(SpecNode),
            LocalNode = symbolic_ts:node_named_child(SpecNode, N - 1),
            [import_binding_fact(LocalNode, Src, PathAtom, ModuleScope)];
        _ -> []
    end.

import_binding_fact(IdNode, Src, PathAtom, ModuleScope) ->
    {var_decl, node_id(PathAtom, IdNode), to_atom(symbolic_ts:node_text(IdNode, Src)),
     'import', ModuleScope, PathAtom, line(IdNode)}.

%% export_decl/4: what name (if any) an export_statement makes public,
%% and under what shape (named/default/wildcard). A wrapped declaration
%% (`export function f() {}`, `export const x = 1`) needs no special
%% attribution walk of its own here — its "declaration" field is a real
%% function_declaration/lexical_declaration node, already walked
%% normally by walk_scope/5's generic fallthrough (defines/5, var_decl/6
%% etc. all still get produced exactly as if `export` weren't there).
exports(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?EXPORT_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"e", N} <- Caps]),
    lists:flatmap(fun(N) -> export_facts(N, Src, PathAtom) end, Nodes).

export_facts(N, Src, PathAtom) ->
    DeclNode = symbolic_ts:node_child_by_field_name(N, <<"declaration">>),
    case symbolic_ts:node_is_null(DeclNode) of
        false -> exported_declaration_facts(DeclNode, Src, PathAtom);
        true -> exported_other_facts(N, Src, PathAtom)
    end.

exported_declaration_facts(DeclNode, Src, PathAtom) ->
    case symbolic_ts:node_type(DeclNode) of
        "function_declaration" ->
            NameNode = symbolic_ts:node_child_by_field_name(DeclNode, <<"name">>),
            [{export_decl, to_atom(symbolic_ts:node_text(NameNode, Src)), named, PathAtom, line(NameNode)}];
        "lexical_declaration" -> exported_variable_names(DeclNode, Src, PathAtom);
        "variable_declaration" -> exported_variable_names(DeclNode, Src, PathAtom);
        _ -> []
    end.

%% `export const a = 1, b = 2;` — one export_decl/4 fact per declarator,
%% same "only a plain identifier name" limit walk_declaration/6 already
%% has for var_decl/6 (a destructured export name is skipped).
exported_variable_names(DeclNode, Src, PathAtom) ->
    N = symbolic_ts:node_named_child_count(DeclNode),
    lists:flatmap(
        fun(I) ->
            Declarator = symbolic_ts:node_named_child(DeclNode, I),
            case symbolic_ts:node_type(Declarator) of
                "variable_declarator" ->
                    NameNode = symbolic_ts:node_child_by_field_name(Declarator, <<"name">>),
                    case symbolic_ts:node_type(NameNode) of
                        "identifier" ->
                            [{export_decl, to_atom(symbolic_ts:node_text(NameNode, Src)),
                              named, PathAtom, line(NameNode)}];
                        _ -> []
                    end;
                _ -> []
            end
        end, lists:seq(0, N - 1)).

%% An export_statement with a null "declaration" field: `export { ... }`
%% (dispatch to export_clause_facts/4), `export default ...` (Name is
%% always the literal atom 'default' — the export SLOT's own name in ES
%% module semantics, not whatever expression fills it), or
%% `export * from "...";` (Name is `undefined` — no specific name at all).
exported_other_facts(N, Src, PathAtom) ->
    case symbolic_ts:node_named_child_count(N) of
        0 -> [];
        _ ->
            Child = symbolic_ts:node_named_child(N, 0),
            case symbolic_ts:node_type(Child) of
                "export_clause" -> export_clause_facts(Child, Src, PathAtom, line(N));
                "string" -> [{export_decl, undefined, wildcard, PathAtom, line(N)}];
                _ -> [{export_decl, 'default', default, PathAtom, line(N)}]
            end
    end.

export_clause_facts(ClauseNode, Src, PathAtom, Line) ->
    N = symbolic_ts:node_named_child_count(ClauseNode),
    lists:flatmap(
        fun(I) -> export_specifier_fact(symbolic_ts:node_named_child(ClauseNode, I), Src, PathAtom, Line) end,
        lists:seq(0, N - 1)).

%% export_specifier: one child (`{a}` — exported under its own name) or
%% two (`{b as d}` — local, then the chosen public alias). Either way
%% the LAST child is the real PUBLIC name consumers of this module see
%% — the opposite half of import_specifier_binding/4's identical "last
%% child wins" rule, which cares about the LOCAL name instead.
export_specifier_fact(SpecNode, Src, PathAtom, Line) ->
    case symbolic_ts:node_type(SpecNode) of
        "export_specifier" ->
            N = symbolic_ts:node_named_child_count(SpecNode),
            PublicNode = symbolic_ts:node_named_child(SpecNode, N - 1),
            [{export_decl, to_atom(symbolic_ts:node_text(PublicNode, Src)), named, PathAtom, Line}];
        _ -> []
    end.

%% stmt_block/6 + stmt/6 + last_switch_case/1: statement/block
%% structure. A real {} block (statement_block) and the two switch-arm
%% shapes (switch_case/switch_default, which have no wrapping block
%% node at all — their own children ARE their statement list directly,
%% confirmed empirically) all need the same treatment, just via
%% different queries (see ?STMT_BLOCK_QUERIES) since each is captured
%% by a different node type.
stmt_blocks(Lang, Root, Src, PathAtom) ->
    lists:flatmap(
        fun({Kind, Query}) -> stmt_block_facts(Lang, Root, Src, PathAtom, Kind, Query) end,
        ?STMT_BLOCK_QUERIES).

stmt_block_facts(Lang, Root, Src, PathAtom, Kind, Query) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, Query),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"b", N} <- Caps]),
    lists:flatmap(fun(N) -> stmt_block_fact_set(N, Src, PathAtom, Kind) end, Nodes).

stmt_block_fact_set(N, Src, PathAtom, Kind) ->
    BlockId = node_id(PathAtom, N),
    {Caller, CallerArity} = caller_info(N, Src),
    BlockFact = {stmt_block, BlockId, Caller, CallerArity, Kind, PathAtom, line(N)},
    SkipNode = case Kind of
        switch_case -> symbolic_ts:node_child_by_field_name(N, <<"value">>);
        _ -> undefined
    end,
    StmtFacts = block_stmt_facts(N, BlockId, SkipNode, PathAtom),
    LastCaseFact =
        case Kind of
            block -> [];
            _ -> last_switch_case_fact(N, BlockId)
        end,
    [BlockFact | StmtFacts] ++ LastCaseFact.

%% Every named child of the block/case/default IS a direct statement,
%% in source order, except a comment — a comment is an ordinary named
%% child of its enclosing block (see this module's own header comment
%% for why), and including one here would make an entirely ordinary
%% trailing comment after a `return` look like unreachable code — and,
%% for a switch_case specifically, its own case *value* (`case 1:`'s
%% `1`, confirmed to be its own addressable "value" field, always its
%% first child in practice but identified by field, not position): a
%% real bug found by actually running this against a `case 1: case 2:
%% foo(); break;`-shaped switch — including the value as a "statement"
%% meant an empty case (`case 1:` alone, immediately falling into the
%% next) could never register as truly empty, defeating the whole
%% point of the empty-case-stacking exemption `no_fallthrough_case/5`
%% needs. Compared by identity (matching byte span), not position, so
%% it's correct regardless of where the grammar actually places it.
block_stmt_facts(BlockNode, BlockId, SkipNode, PathAtom) ->
    SkipId = case SkipNode of
        undefined -> undefined;
        _ -> case symbolic_ts:node_is_null(SkipNode) of
            true -> undefined;
            false -> node_id(PathAtom, SkipNode)
        end
    end,
    N = symbolic_ts:node_named_child_count(BlockNode),
    lists:filtermap(
        fun(Index) ->
            Child = symbolic_ts:node_named_child(BlockNode, Index),
            ChildId = node_id(PathAtom, Child),
            case {symbolic_ts:node_type(Child), ChildId} of
                {"comment", _} -> false;
                {_, SkipId} -> false;
                {Type, _} -> {true, {stmt, ChildId, BlockId, Index, to_atom(Type), PathAtom, line(Child)}}
            end
        end, lists:seq(0, N - 1)).

%% A switch_case/switch_default is "last" for fallthrough purposes when
%% nothing case-shaped follows it — its own next sibling is either
%% `undefined` (genuinely the last child in switch_body) or some other
%% non-case node (none exist in practice, but this doesn't assume that).
last_switch_case_fact(N, BlockId) ->
    case symbolic_ts:node_next_sibling(N) of
        undefined -> [{last_switch_case, BlockId}];
        Next ->
            case symbolic_ts:node_type(Next) of
                "switch_case" -> [];
                "switch_default" -> [];
                _ -> [{last_switch_case, BlockId}]
            end
    end.

%% braceless_body/5: an if/else/for/while whose body is a single bare
%% statement, not a real {} block — if_statement uses "consequence"/
%% "alternative" fields, for_statement/while_statement use "body",
%% confirmed empirically (different field names per construct, same
%% story as every other per-construct field lookup in this module).
braceless_bodies(Lang, Root, Src, PathAtom) ->
    if_braceless_bodies(Lang, Root, Src, PathAtom)
        ++ loop_braceless_bodies(Lang, Root, Src, PathAtom, 'for', <<"(for_statement) @b">>)
        ++ loop_braceless_bodies(Lang, Root, Src, PathAtom, 'while', <<"(while_statement) @b">>).

if_braceless_bodies(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, <<"(if_statement) @b">>),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"b", N} <- Caps]),
    lists:flatmap(
        fun(N) ->
            {Caller, CallerArity} = caller_info(N, Src),
            braceless_field_fact(N, <<"consequence">>, 'if', Caller, CallerArity, PathAtom, Src)
                ++ else_braceless_fact(N, Caller, CallerArity, PathAtom)
        end, Nodes).

%% "alternative" is always wrapped in an else_clause node (confirmed
%% empirically — unlike "consequence", which holds the statement
%% directly), so it's unwrapped before the same brace check applies.
%% An `else if` chain (else_clause's own child is itself an
%% if_statement) is never a curly violation for the else branch
%% itself — that's ordinary chaining, and the nested if is checked
%% independently for its own consequence/alternative.
else_braceless_fact(IfNode, Caller, CallerArity, PathAtom) ->
    Alt = symbolic_ts:node_child_by_field_name(IfNode, <<"alternative">>),
    case symbolic_ts:node_is_null(Alt) of
        true -> [];
        false ->
            Body = symbolic_ts:node_named_child(Alt, 0),
            case symbolic_ts:node_type(Body) of
                "statement_block" -> [];
                "if_statement" -> [];
                _ -> [{braceless_body, Caller, CallerArity, 'else', PathAtom, line(Body)}]
            end
    end.

loop_braceless_bodies(Lang, Root, Src, PathAtom, Kind, Query) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, Query),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"b", N} <- Caps]),
    lists:flatmap(
        fun(N) ->
            {Caller, CallerArity} = caller_info(N, Src),
            braceless_field_fact(N, <<"body">>, Kind, Caller, CallerArity, PathAtom, Src)
        end, Nodes).

%% A field is only present (an `else` may not exist at all — node_is_null
%% guards that, same as every other optional-field lookup in this
%% module) and only reported when its own node type isn't statement_block.
braceless_field_fact(N, FieldName, Kind, Caller, CallerArity, PathAtom, _Src) ->
    Field = symbolic_ts:node_child_by_field_name(N, FieldName),
    case symbolic_ts:node_is_null(Field) of
        true -> [];
        false ->
            case symbolic_ts:node_type(Field) of
                "statement_block" -> [];
                _ -> [{braceless_body, Caller, CallerArity, Kind, PathAtom, line(Field)}]
            end
    end.

%% return_stmt/5: HasValue is whether a return_statement wraps a value
%% (`return x;`) or not (a bare `return;`, zero named children —
%% confirmed empirically). Powers consistent_return/3 in
%% .symbolic/rules.pl, which needs no path-sensitive control-flow
%% analysis at all — just every return in one function agreeing on
%% whether it specifies a value.
return_stmts(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?RETURN_STMT_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"r", N} <- Caps]),
    lists:map(fun(N) -> return_stmt_fact(N, Src, PathAtom) end, Nodes).

return_stmt_fact(N, Src, PathAtom) ->
    {Caller, CallerArity} = caller_info(N, Src),
    HasValue = symbolic_ts:node_named_child_count(N) > 0,
    {return_stmt, Caller, CallerArity, HasValue, PathAtom, line(N)}.

%% One branch/5 fact per decision point (see ?BRANCH_QUERIES), attributed
%% to its enclosing function via caller_info/2 — the exact same walk-up
%% local_call_fact/3 uses for calls/5's Caller/CallerArity.
branches(Lang, Root, Src, PathAtom) ->
    lists:flatmap(
        fun({Kind, Query}) -> branch_facts(Lang, Root, Src, PathAtom, Kind, Query) end,
        ?BRANCH_QUERIES).

branch_facts(Lang, Root, Src, PathAtom, Kind, Query) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, Query),
    Caps = symbolic_ts:query_capture(Root, Q),
    lists:usort([branch_fact(N, Src, PathAtom, Kind) || {"b", N} <- Caps]).

branch_fact(N, Src, PathAtom, Kind) ->
    {Caller, CallerArity} = caller_info(N, Src),
    {branch, Caller, CallerArity, Kind, PathAtom, line(N)}.

%% Expression content: what a decision point's condition actually
%% compares, not just that it exists — branch/5 stops at "an if is
%% here." A node's own node_start_byte/1 is the identity (`Id`) this
%% fact family keys on: unlike every other fact so far, a rule over
%% this one needs to reference *one specific operand of one specific
%% expression*, possibly nested inside another expression on the same
%% Line, so (Fun, Arity, File, Line) alone isn't precise enough.
%%
%% binary_expression/unary_expression both have addressable
%% left/right/operator (binary) or argument/operator (unary, NOT
%% "operand" - confirmed empirically) fields, so one query each
%% captures every operator directly via node_text, unlike
%% ts_extract_erlang.erl's binary_op_expr/unary_op_expr which have no
%% fields at all and need one literal-token query per known operator.
%%
%% A nested expression (`x == y && z`) needs no special handling here:
%% binary_exprs/1 and unary_exprs/1's queries already match every
%% occurrence regardless of nesting depth, so the inner expression gets
%% its own expr/6 fact independently — operand_facts/7 just links to
%% the Id that fact already has, via node_start_byte/1 on the same node.
exprs(Lang, Root, Src, PathAtom) ->
    binary_exprs(Lang, Root, Src, PathAtom) ++ unary_exprs(Lang, Root, Src, PathAtom)
        ++ sequence_exprs(Lang, Root, Src, PathAtom).

binary_exprs(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?BINARY_EXPR_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"b", N} <- Caps]),
    lists:flatmap(fun(N) -> binary_expr_facts(N, Src, PathAtom) end, Nodes).

binary_expr_facts(N, Src, PathAtom) ->
    Id = node_id(PathAtom, N),
    {Caller, CallerArity} = caller_info(N, Src),
    OpNode = symbolic_ts:node_child_by_field_name(N, <<"operator">>),
    ExprFact = {expr, Id, Caller, CallerArity, binary, PathAtom, line(N)},
    OpFact = {expr_operator, Id, to_atom(symbolic_ts:node_text(OpNode, Src))},
    LeftNode = symbolic_ts:node_child_by_field_name(N, <<"left">>),
    RightNode = symbolic_ts:node_child_by_field_name(N, <<"right">>),
    [ExprFact, OpFact]
        ++ operand_facts(Id, left, LeftNode, Caller, CallerArity, Src, PathAtom)
        ++ operand_facts(Id, right, RightNode, Caller, CallerArity, Src, PathAtom).

unary_exprs(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?UNARY_EXPR_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"b", N} <- Caps]),
    lists:flatmap(fun(N) -> unary_expr_facts(N, Src, PathAtom) end, Nodes).

unary_expr_facts(N, Src, PathAtom) ->
    Id = node_id(PathAtom, N),
    {Caller, CallerArity} = caller_info(N, Src),
    OpNode = symbolic_ts:node_child_by_field_name(N, <<"operator">>),
    ExprFact = {expr, Id, Caller, CallerArity, unary, PathAtom, line(N)},
    OpFact = {expr_operator, Id, to_atom(symbolic_ts:node_text(OpNode, Src))},
    ArgNode = symbolic_ts:node_child_by_field_name(N, <<"argument">>),
    [ExprFact, OpFact] ++ operand_facts(Id, operand, ArgNode, Caller, CallerArity, Src, PathAtom).

%% ESLint no-sequences: the comma operator. One expr/6 fact (Kind=sequence)
%% per node, one expr_operand/3 per child, indexed 0.. — deliberately NOT
%% folded into binary_exprs/unary_exprs above (those assume exactly
%% left/right or one operand; a sequence_expression has 2+ children with
%% no such shape).
sequence_exprs(Lang, Root, Src, PathAtom) ->
    {Q, _, _} = symbolic_ts:query_new(Lang, ?SEQUENCE_EXPR_QUERY),
    Caps = symbolic_ts:query_capture(Root, Q),
    Nodes = lists:usort([N || {"s", N} <- Caps]),
    lists:flatmap(fun(N) -> sequence_expr_facts(N, Src, PathAtom) end, Nodes).

sequence_expr_facts(N, Src, PathAtom) ->
    Id = node_id(PathAtom, N),
    {Caller, CallerArity} = caller_info(N, Src),
    ExprFact = {expr, Id, Caller, CallerArity, sequence, PathAtom, line(N)},
    Count = symbolic_ts:node_named_child_count(N),
    OperandFacts = lists:flatmap(
        fun(I) ->
            Child = symbolic_ts:node_named_child(N, I),
            operand_facts(Id, I, Child, Caller, CallerArity, Src, PathAtom)
        end, lists:seq(0, Count - 1)),
    [ExprFact | OperandFacts].

%% Classify one operand node: a literal gets its own literal/7 fact, a
%% bare identifier gets expr_ref/6, and anything else (notably a nested
%% binary/unary expression — already captured independently, see
%% exprs/4's own doc comment) needs no new fact, just the expr_operand
%% link to the Id that capture already produced.
operand_facts(ParentId, Role, Node, Caller, CallerArity, Src, PathAtom) ->
    ChildId = node_id(PathAtom, Node),
    Link = {expr_operand, ParentId, Role, ChildId},
    case classify_literal(Node, Src) of
        {LitKind, Value, RawText} ->
            [Link, {literal, ChildId, Caller, CallerArity, LitKind, Value, PathAtom, line(Node), RawText}];
        no ->
            case symbolic_ts:node_type(Node) of
                "identifier" ->
                    [Link, {expr_ref, ChildId, Caller, CallerArity,
                        to_atom(symbolic_ts:node_text(Node, Src)), PathAtom, line(Node)}];
                _ ->
                    [Link]
            end
    end.

%% number/string/true/false/null are TypeScript's own literal node
%% types. `string` wraps an unquoted string_fragment child (confirmed
%% empirically — no manual quote-stripping needed); an empty string
%% ("") has no such child at all. The 3rd element, RawText, is the
%% WHOLE literal node's own verbatim source text — captured before
%% parse_number/1's normalization or string_fragment_text/2's unquoting
%% ever runs, so a rule needing the original digits/escapes/quote style
%% (no-octal, no-loss-of-precision, no-useless-escape, ...) has them; the
%% already-parsed Value stays exactly as before for everything else.
classify_literal(Node, Src) ->
    case symbolic_ts:node_type(Node) of
        "number" -> {number, parse_number(symbolic_ts:node_text(Node, Src)), to_text(symbolic_ts:node_text(Node, Src))};
        "string" -> {string, to_text(string_fragment_text(Node, Src)), to_text(symbolic_ts:node_text(Node, Src))};
        "true" -> {boolean, true, to_text(symbolic_ts:node_text(Node, Src))};
        "false" -> {boolean, false, to_text(symbolic_ts:node_text(Node, Src))};
        "null" -> {null, null, to_text(symbolic_ts:node_text(Node, Src))};
        _ -> no
    end.

string_fragment_text(Node, Src) ->
    case symbolic_ts:node_named_child_count(Node) of
        0 -> "";
        _ -> symbolic_ts:node_text(symbolic_ts:node_named_child(Node, 0), Src)
    end.

%% JS/TS numeric literals allow things Erlang's own list_to_integer/1
%% and list_to_float/1 don't understand at all, so the raw node text
%% needs normalizing before either BIF sees it (issue #1 — confirmed
%% empirically, not assumed: list_to_integer("0b100000") badargs exactly
%% like list_to_integer("0b1_00000") does, so a fix that only strips `_`
%% is incomplete):
%%   - `_` as a purely cosmetic digit separator (5_000, 1_000_000) —
%%     stripped outright, same treatment real JS/TS engines give it.
%%   - a `0x`/`0b`/`0o` radix prefix (0x1F, 0b101, 0o17) — Erlang's
%%     list_to_integer/1 has no concept of one at all; parsed via the
%%     2-arity `list_to_integer(Digits, Base)` instead, prefix stripped.
%%   - a trailing BigInt `n` suffix (100n, 0x1Fn) — Erlang integers are
%%     already arbitrary-precision, so this is just stripped; the value
%%     underneath is parsed the same way as a non-BigInt integer.
%%   - a bare-exponent mantissa with no decimal point at all (1e6, 2E10
%%     — issue #4) — handled one level down, in
%%     parse_normalized_number/1's own fallback to list_to_float/1,
%%     since it only matters for the float branch, not the integer one.
%% Order matters: strip `_` and the `n` suffix BEFORE checking for a
%% radix prefix, so `0x1_Fn` normalizes to `0x1F` before the prefix check
%% ever runs.
parse_number(Text0) ->
    Text1 = [C || C <- Text0, C =/= $_],
    Text2 = strip_bigint_suffix(Text1),
    parse_normalized_number(Text2).

strip_bigint_suffix(Text) ->
    case lists:last(Text) of
        $n -> lists:droplast(Text);
        _ -> Text
    end.

parse_normalized_number([$0, Radix | Digits]) when Radix =:= $x; Radix =:= $X ->
    list_to_integer(Digits, 16);
parse_normalized_number([$0, Radix | Digits]) when Radix =:= $b; Radix =:= $B ->
    list_to_integer(Digits, 2);
parse_normalized_number([$0, Radix | Digits]) when Radix =:= $o; Radix =:= $O ->
    list_to_integer(Digits, 8);
parse_normalized_number(Text) ->
    try list_to_integer(Text)
    catch error:badarg -> list_to_float(ensure_decimal_point(Text))
    end.

%% Erlang requires a digit on each side of the decimal point in a float,
%% while JavaScript also permits `.1`, `214.`, and bare exponents such as
%% `1e6`. Normalize only the mantissa before list_to_float/1; preserve the
%% original token separately in the literal fact.
ensure_decimal_point(Text) ->
    {Mantissa, Exponent} = lists:splitwith(
        fun(C) -> C =/= $e andalso C =/= $E end, Text),
    ensure_decimal_mantissa(Mantissa, Exponent) ++ Exponent.

ensure_decimal_mantissa([$. | Rest], _Exponent) when Rest =/= [] ->
    "0." ++ Rest;
ensure_decimal_mantissa([], _Exponent) ->
    [];
ensure_decimal_mantissa(Mantissa, Exponent) ->
    case lists:member($., Mantissa) of
        false when Exponent =/= [] -> Mantissa ++ ".0";
        false -> Mantissa;
        true ->
            case lists:last(Mantissa) of
                $. -> Mantissa ++ "0";
                _ -> Mantissa
            end
    end.

%% A node's identity for the expr/literal/expr_ref fact family. Needs
%% BOTH start and end byte, not start alone: a binary expression and
%% its own leftmost operand routinely start at the same byte (`x == x`
%% — the expression and its left `x` both start where `x` starts), so
%% {File, StartByte} alone collides — found empirically, by running
%% this against a real `x == x` snippet and seeing the left operand's
%% Id come back identical to its parent expression's. A byte SPAN can't
%% collide: no two distinct nodes in one parse occupy the identical
%% range. Every other fact so far keys on (Fun, Arity, File, Line)
%% alone; this family needs finer precision (see exprs/4's own doc
%% comment).
node_id(PathAtom, Node) ->
    {PathAtom, symbolic_ts:node_start_byte(Node), symbolic_ts:node_end_byte(Node)}.

%% Variable/scope facts: scope/4, var_decl/6, var_ref/6, resolves_to/2.
%% Unlike every other fact family in this module, this isn't a flat
%% query_capture/2 pass — no single query pattern can express "which
%% scope is this identifier in," so this is a real top-down recursive
%% walk over the whole tree instead, threading two accumulators:
%% Scope (the nearest enclosing scope, for let/const/param and for
%% where a reference starts its lookup) and FuncScope (the nearest
%% enclosing function-or-module scope, for `var`'s hoisting — a `var`
%% declared inside a nested block still belongs to the function, not
%% the block, confirmed against real nested-block/for-loop snippets;
%% see docs/prolog-schema.md).
%%
%% Two passes, not one: walk_scope/5 below only collects scope/var_decl
%% facts and *raw* references (Name, starting Scope, RefKind — not yet
%% resolved), then resolve_refs/3 resolves every reference against the
%% complete declaration set once the whole tree has been walked. A
%% single combined pass would get this wrong for a reference that
%% textually precedes its own declaration in the same block.
%%
%% Deliberately out of scope (skipped, not mis-tracked): destructured
%% declarations/assignments (`let {a,b} = x`, `[a,b] = x`) — a
%% variable_declarator's "name" field or an assignment's "left" field
%% that isn't a bare identifier is silently not turned into a fact;
%% for-in/for-of (same mechanism as for_statement, needs its own field
%% verification); a globals allowlist — resolves_to(Ref, undefined)
%% means "not declared in anything this walk tracked," which includes
%% every real global (console, Math, ...), not just genuine bugs.
%% Lang (unlike everywhere else this walk needs no query) is only here
%% to hand to imports/5: import bindings are emitted as ordinary
%% var_decl/6 facts (Kind='import', scoped at module level, since ES
%% imports are always top-level) rather than a parallel fact family —
%% unused_var/4, shadowed_var/5, etc. from .symbolic/rules.pl already
%% apply to an unused/shadowed import for free as a result.
%%
%% ImportFacts is computed BEFORE resolve_refs/3, not after — a real
%% bug found by actually running this against a file with both an
%% import and a later reference to it: resolve_refs/3 only ever saw
%% walk_scope/5's own DeclFacts, so an import binding didn't exist yet
%% as far as the resolver was concerned, and EVERY reference to an
%% imported name came back resolves_to(_, undefined) — indistinguishable
%% from a genuinely undeclared name, anywhere in the file, not just
%% inside an export specifier. resolve_refs/3's DeclIndex builder
%% already pattern-matches specifically on {var_decl, ...} tuples (a
%% list comprehension, safe to feed it import_decl/4 facts mixed in too
%% — they're simply ignored), so folding ImportFacts into the same
%% DeclFacts list resolve_refs/3 consults is the whole fix.
scope_facts(Lang, Root, Src, PathAtom) ->
    ModuleScope = node_id(PathAtom, Root),
    {DeclFacts, ScopeFacts, RawRefs} = walk_scope(Root, ModuleScope, ModuleScope, Src, PathAtom),
    AllScopeFacts = [{scope, ModuleScope, module, none, PathAtom} | ScopeFacts],
    ImportFacts = imports(Lang, Root, Src, PathAtom, ModuleScope),
    AllDeclFacts = DeclFacts ++ ImportFacts,
    RefFacts = resolve_refs(RawRefs, AllDeclFacts, AllScopeFacts),
    AllScopeFacts ++ AllDeclFacts ++ RefFacts.

%% -> {DeclFacts, ScopeFacts, RawRefs}; RawRefs :: [{RefId, Name, Scope, RefKind, Line}]
walk_scope(Node, Scope, FuncScope, Src, PathAtom) ->
    case symbolic_ts:node_is_null(Node) of
        true ->
            {[], [], []};
        false ->
            case symbolic_ts:node_type(Node) of
                "function_declaration" -> walk_function(Node, Scope, Src, PathAtom);
                "function_expression" -> walk_function(Node, Scope, Src, PathAtom);
                "arrow_function" -> walk_function(Node, Scope, Src, PathAtom);
                "generator_function_declaration" -> walk_function(Node, Scope, Src, PathAtom);
                "statement_block" -> walk_block(Node, Scope, FuncScope, Src, PathAtom);
                "for_statement" -> walk_for(Node, Scope, FuncScope, Src, PathAtom);
                "lexical_declaration" ->
                    walk_declaration(Node, Scope, FuncScope, Src, PathAtom, decl_kind_of_lexical(Node, Src));
                "variable_declaration" ->
                    walk_declaration(Node, Scope, FuncScope, Src, PathAtom, 'var');
                "assignment_expression" -> walk_assignment(Node, Scope, FuncScope, Src, PathAtom, write);
                "augmented_assignment_expression" ->
                    walk_assignment(Node, Scope, FuncScope, Src, PathAtom, read_write);
                "import_statement" ->
                    %% Import bindings are handled entirely by imports/5
                    %% (they're declarations, introduced here, not
                    %% references) — recursing generically would treat
                    %% every imported name as a phantom read instead.
                    {[], [], []};
                "export_specifier" ->
                    %% `export { a, b as d }`: child 0 (a/b) is a real
                    %% reference to an existing local binding, worth
                    %% walking normally; a second child, if present
                    %% (d), is only the chosen PUBLIC name — not a
                    %% reference to anything, so it's deliberately not
                    %% visited (export_decl/4 in .symbolic/rules.pl
                    %% captures it directly, via exports/4's own pass).
                    walk_scope(symbolic_ts:node_named_child(Node, 0), Scope, FuncScope, Src, PathAtom);
                "identifier" ->
                    {[], [], [{node_id(PathAtom, Node), to_atom(symbolic_ts:node_text(Node, Src)),
                               Scope, read, line(Node)}]};
                _ -> walk_children(Node, Scope, FuncScope, Src, PathAtom)
            end
    end.

%% Generic recurse: every named child, same Scope/FuncScope, facts merged.
walk_children(Node, Scope, FuncScope, Src, PathAtom) ->
    N = symbolic_ts:node_named_child_count(Node),
    lists:foldl(
        fun(I, {Ds, Ss, Rs}) ->
            {D1, S1, R1} = walk_scope(symbolic_ts:node_named_child(Node, I), Scope, FuncScope, Src, PathAtom),
            {Ds ++ D1, Ss ++ S1, Rs ++ R1}
        end, {[], [], []}, lists:seq(0, N - 1)).

%% function_declaration/function_expression/arrow_function all become a
%% new `function`-kind scope covering both their parameters and body.
walk_function(Node, ParentScope, Src, PathAtom) ->
    NewScope = node_id(PathAtom, Node),
    ScopeFact = {scope, NewScope, function, ParentScope, PathAtom},
    ParamDecls = param_decls(Node, NewScope, Src, PathAtom),
    Body = symbolic_ts:node_child_by_field_name(Node, <<"body">>),
    {BodyDecls, BodyScopes, BodyRefs} = walk_body(Body, NewScope, Src, PathAtom),
    {ParamDecls ++ BodyDecls, [ScopeFact | BodyScopes], BodyRefs}.

%% The function's own immediate body gets no *extra* block scope of its
%% own (a param and a body-level `let` of the same name are meant to
%% collide in the same scope, not shadow across an invisible extra
%% layer) — recurse into its children directly rather than dispatching
%% back through walk_scope/5, which would create one via the
%% "statement_block" -> walk_block/4 case. An arrow function's bare
%% expression body (`x => x + 1`, no block at all) has no such concern.
walk_body(Body, FuncScope, Src, PathAtom) ->
    case symbolic_ts:node_type(Body) of
        "statement_block" -> walk_children(Body, FuncScope, FuncScope, Src, PathAtom);
        _ -> walk_scope(Body, FuncScope, FuncScope, Src, PathAtom)
    end.

%% A function/arrow's parameters: `parameter` (singular) is the bare
%% identifier of a single unparenthesized arrow param (`x => ...` — no
%% formal_parameters wrapper at all, confirmed empirically); otherwise
%% `parameters` wraps one required_parameter/optional_parameter per
%% param. A destructured parameter (`{a,b}`) has no plain identifier at
%% its own first named child and is silently skipped — out of scope.
param_decls(FnNode, Scope, Src, PathAtom) ->
    Bare = symbolic_ts:node_child_by_field_name(FnNode, <<"parameter">>),
    case symbolic_ts:node_is_null(Bare) of
        false ->
            [param_decl_fact(Bare, Scope, Src, PathAtom)];
        true ->
            Params = symbolic_ts:node_child_by_field_name(FnNode, <<"parameters">>),
            case symbolic_ts:node_is_null(Params) of
                true -> [];
                false ->
                    N = symbolic_ts:node_named_child_count(Params),
                    lists:filtermap(
                        fun(I) ->
                            Wrapper = symbolic_ts:node_named_child(Params, I),
                            case identifier_of(Wrapper) of
                                {ok, IdNode} -> {true, param_decl_fact(IdNode, Scope, Src, PathAtom)};
                                error -> false
                            end
                        end, lists:seq(0, N - 1))
            end
    end.

%% A parameter wrapper's own bare name — itself if already an
%% identifier, else its first named child if THAT'S an identifier.
%% Anything else (a destructured pattern) is out of scope for v1.
identifier_of(Node) ->
    case symbolic_ts:node_type(Node) of
        "identifier" ->
            {ok, Node};
        _ ->
            case symbolic_ts:node_named_child_count(Node) of
                0 -> error;
                _ ->
                    Child = symbolic_ts:node_named_child(Node, 0),
                    case symbolic_ts:node_type(Child) of
                        "identifier" -> {ok, Child};
                        _ -> error
                    end
            end
    end.

param_decl_fact(IdNode, Scope, Src, PathAtom) ->
    {var_decl, node_id(PathAtom, IdNode), to_atom(symbolic_ts:node_text(IdNode, Src)),
     param, Scope, PathAtom, line(IdNode)}.

%% Any other statement_block (an if/while/try/bare-block body) — a new
%% `block`-kind scope, FuncScope unchanged (blocks never host `var`'s
%% hoisting target).
walk_block(Node, ParentScope, FuncScope, Src, PathAtom) ->
    NewScope = node_id(PathAtom, Node),
    ScopeFact = {scope, NewScope, block, ParentScope, PathAtom},
    {Ds, Ss, Rs} = walk_children(Node, NewScope, FuncScope, Src, PathAtom),
    {Ds, [ScopeFact | Ss], Rs}.

%% A for-loop's header (`for (let i = 0; ...)`) is its own block scope,
%% covering the header's own declarations; its body statement_block, if
%% present, gets a further nested block scope of its own via the normal
%% walk_children -> walk_scope dispatch — one extra harmless scope
%% layer, not a correctness problem (nothing needs to see across it
%% from outside the loop either way).
walk_for(Node, ParentScope, FuncScope, Src, PathAtom) ->
    NewScope = node_id(PathAtom, Node),
    ScopeFact = {scope, NewScope, block, ParentScope, PathAtom},
    {Ds, Ss, Rs} = walk_children(Node, NewScope, FuncScope, Src, PathAtom),
    {Ds, [ScopeFact | Ss], Rs}.

%% lexical_declaration (let/const) or variable_declaration (var) — Kind
%% decides which scope accumulator the declaration lands in: `var`
%% hoists to FuncScope, let/const/param stay in the immediate Scope.
%% Only a plain-identifier "name" becomes a var_decl (destructured names
%% are skipped, not mis-tracked); the initializer ("value") is walked
%% normally so identifiers inside it become ordinary references.
%%
%% var_decl_initialized/1 is a separate, additive fact (not a wider
%% var_decl/7) recording whether a declarator actually has a "value" —
%% `.symbolic/rules.pl`'s prefer_const/4 needs it to avoid ever
%% suggesting `const x;` for a bare `let x;`, which isn't valid syntax.
walk_declaration(Node, Scope, FuncScope, Src, PathAtom, Kind) ->
    DeclScope = case Kind of 'var' -> FuncScope; _ -> Scope end,
    N = symbolic_ts:node_named_child_count(Node),
    lists:foldl(
        fun(I, {Ds, Ss, Rs}) ->
            Declarator = symbolic_ts:node_named_child(Node, I),
            case symbolic_ts:node_type(Declarator) of
                "variable_declarator" ->
                    NameNode = symbolic_ts:node_child_by_field_name(Declarator, <<"name">>),
                    ValueNode = symbolic_ts:node_child_by_field_name(Declarator, <<"value">>),
                    HasValue = not symbolic_ts:node_is_null(ValueNode),
                    DeclFacts =
                        case symbolic_ts:node_type(NameNode) of
                            "identifier" ->
                                DeclId = node_id(PathAtom, NameNode),
                                [{var_decl, DeclId, to_atom(symbolic_ts:node_text(NameNode, Src)),
                                  Kind, DeclScope, PathAtom, line(NameNode)}]
                                ++ [{var_decl_initialized, DeclId} || HasValue];
                            _ -> []
                        end,
                    {ValDs, ValSs, ValRs} =
                        case HasValue of
                            false -> {[], [], []};
                            true -> walk_scope(ValueNode, Scope, FuncScope, Src, PathAtom)
                        end,
                    {Ds ++ DeclFacts ++ ValDs, Ss ++ ValSs, Rs ++ ValRs};
                _ ->
                    {Ds, Ss, Rs}
            end
        end, {[], [], []}, lists:seq(0, N - 1)).

%% `let`/`const` are the SAME node type (lexical_declaration) — the
%% grammar doesn't distinguish them structurally, confirmed empirically
%% (a literal-token query matches either). node_text/2 on the
%% declaration's own span starts exactly at the keyword (no leading
%% whitespace), so a prefix check is reliable here — there's no
%% per-node literal-token query available mid-walk the way there is for
%% a query_capture/2 pass.
decl_kind_of_lexical(Node, Src) ->
    case lists:prefix("const", symbolic_ts:node_text(Node, Src)) of
        true -> const;
        false -> 'let'
    end.

%% assignment_expression (RefKind write) / augmented_assignment_expression
%% (RefKind read_write, e.g. `+=` — it reads the old value too). Only a
%% plain-identifier "left" becomes a reference (a destructured target
%% is skipped); "right" is walked normally.
walk_assignment(Node, Scope, FuncScope, Src, PathAtom, RefKind) ->
    LeftNode = symbolic_ts:node_child_by_field_name(Node, <<"left">>),
    RightNode = symbolic_ts:node_child_by_field_name(Node, <<"right">>),
    LeftRefs =
        case symbolic_ts:node_type(LeftNode) of
            "identifier" ->
                [{node_id(PathAtom, LeftNode), to_atom(symbolic_ts:node_text(LeftNode, Src)),
                  Scope, RefKind, line(LeftNode)}];
            _ -> []
        end,
    {RightDs, RightSs, RightRs} = walk_scope(RightNode, Scope, FuncScope, Src, PathAtom),
    {RightDs, RightSs, LeftRefs ++ RightRs}.

%% Resolves every raw reference against the complete scope/declaration
%% set built by walk_scope/5 — a plain scope-chain walk (nearest
%% enclosing scope with a matching Name wins, which is exactly
%% shadowing precedence), computed once here rather than left for
%% Prolog to re-walk per query, the same design choice caller_info/2
%% already makes for call attribution.
%% DeclFacts also carries var_decl_initialized/1 facts alongside
%% var_decl/6 ones (walk_declaration/6 emits both from the same
%% declarator) — the comprehension below picks out only the var_decl
%% ones building this index, rather than a foldl whose fun only has a
%% clause for var_decl and crashes on anything else in the same list
%% (found by actually running this against a real `let x = 1;` snippet,
%% not assumed).
resolve_refs(RawRefs, DeclFacts, ScopeFacts) ->
    ScopeIndex = maps:from_list([{Id, Parent} || {scope, Id, _Kind, Parent, _File} <- ScopeFacts]),
    DeclIndex = maps:from_list(
        [{{Scope, Name}, Id} || {var_decl, Id, Name, _Kind, Scope, _File, _Line} <- DeclFacts]),
    lists:flatmap(
        fun({RefId, Name, Scope, RefKind, Line}) ->
            DeclId = resolve_lookup(Name, Scope, ScopeIndex, DeclIndex),
            {PathAtom, _Start, _End} = RefId,
            [{var_ref, RefId, Name, Scope, RefKind, PathAtom, Line},
             {resolves_to, RefId, DeclId}]
        end, RawRefs).

resolve_lookup(Name, Scope, ScopeIndex, DeclIndex) ->
    case maps:find({Scope, Name}, DeclIndex) of
        {ok, DeclId} -> DeclId;
        error ->
            case maps:find(Scope, ScopeIndex) of
                {ok, Parent} when Parent =/= none -> resolve_lookup(Name, Parent, ScopeIndex, DeclIndex);
                _ -> undefined
            end
    end.

comments(Lang, Root, Src, PathAtom) ->
    lists:usort([
        {comment, PathAtom, line(N), clean_join([symbolic_ts:node_text(N, Src)])}
     || N <- ts_extract_common:comment_nodes(Lang, Root)
    ]).

docs(Lang, Root, Src, PathAtom) ->
    RunStarts = [N || N <- ts_extract_common:comment_nodes(Lang, Root), ts_extract_common:is_run_start(N)],
    lists:flatmap(fun(Start) -> doc_facts(Start, Src, PathAtom) end, RunStarts).

%% Walk forward from the first comment in a run, collecting text, until
%% hitting a non-comment sibling (the run's Target — undefined if the
%% run is the last thing in the file).
doc_facts(StartNode, Src, PathAtom) ->
    {Texts, Target} = ts_extract_common:collect_run(StartNode, Src, []),
    case Target =/= undefined andalso definition_name(Target, Src) of
        false -> [];
        {Name, Arity} ->
            DocFact = {doc, Name, Arity, PathAtom, line(Target), clean_join(Texts)},
            [DocFact | jsdoc_tag_facts(Name, Arity, PathAtom, StartNode, Texts)]
    end.

%% Structured @-tag facts, on top of the flattened doc/5 Text above —
%% only attempted for a genuine single JSDoc block comment (`/** ... */`),
%% never a run of consecutive `//` lines or a plain non-doc `/* */` block:
%% the jsdoc grammar's own `_begin`/`_end` rules require exactly those
%% delimiters to parse at all (confirmed empirically — see
%% ts_extract_jsdoc.erl's own header comment), and only ONE raw comment's
%% own text is valid input to it, never clean_join's flattened,
%% delimiter-stripped join of a whole run.
jsdoc_tag_facts(Name, Arity, PathAtom, StartNode, [RawText]) ->
    case lists:prefix("/**", RawText) of
        true -> ts_extract_jsdoc:tags(Name, Arity, PathAtom, line(StartNode), RawText);
        false -> []
    end;
jsdoc_tag_facts(_Name, _Arity, _PathAtom, _StartNode, _Texts) ->
    [].

definition_name(Node, Src) ->
    case symbolic_ts:node_type(Node) of
        "function_declaration" ->
            NameNode = symbolic_ts:node_child_by_field_name(Node, <<"name">>),
            {Arity, _Params} = args_shape(Node, <<"parameters">>, Src),
            {to_atom(symbolic_ts:node_text(NameNode, Src)), Arity};
        "generator_function_declaration" ->
            NameNode = symbolic_ts:node_child_by_field_name(Node, <<"name">>),
            {Arity, _Params} = args_shape(Node, <<"parameters">>, Src),
            {to_atom(symbolic_ts:node_text(NameNode, Src)), Arity};
        _ ->
            false
    end.

%% Walk up to the nearest named declaration or variable-bound function.
%% An unbound arrow may still be an exported factory handler; otherwise
%% keep walking outward and return {undefined, undefined} at the root.
caller_info(Node, Src) ->
    case symbolic_ts:node_type(Node) of
        "function_declaration" ->
            NameNode = symbolic_ts:node_child_by_field_name(Node, <<"name">>),
            {Arity, _Params} = args_shape(Node, <<"parameters">>, Src),
            {to_atom(symbolic_ts:node_text(NameNode, Src)), Arity};
        %% `function* foo(){}` is a distinct node type from
        %% function_declaration (see ?GENERATOR_DEF_QUERY's own doc
        %% comment) — without this clause, every call/branch/expr/await/
        %% yield fact inside a generator's own body silently walked all
        %% the way up past it and came back {undefined, undefined}, a
        %% real bug (found by tracing why a generator's own await_expr
        %% facts came back attributed to nothing).
        "generator_function_declaration" ->
            NameNode = symbolic_ts:node_child_by_field_name(Node, <<"name">>),
            {Arity, _Params} = args_shape(Node, <<"parameters">>, Src),
            {to_atom(symbolic_ts:node_text(NameNode, Src)), Arity};
        "arrow_function" -> caller_info_initializer(Node, Src, arrow_function);
        "function_expression" -> caller_info_initializer(Node, Src, function_expression);
        _ -> caller_info_parent(Node, Src)
    end.

caller_info_initializer(Node, Src, Kind) ->
    case initializer_owner(Node, Src, Kind) of
        undefined -> caller_info_parent(Node, Src);
        Owner -> Owner
    end.

initializer_owner(Node, Src, Kind) ->
    case bound_function(Node, Src) of
        {ok, Name, Arity, _, _} -> {Name, Arity};
        false when Kind =:= arrow_function ->
            case exported_factory_handler(Node, Src) of
                {ok, Name, Arity} -> {Name, Arity};
                false -> undefined
            end;
        false -> undefined
    end.

caller_info_parent(Node, Src) ->
    Parent = symbolic_ts:node_parent(Node),
    case symbolic_ts:node_is_null(Parent) of
        true -> {undefined, undefined};
        false -> caller_info(Parent, Src)
    end.

%% A top-level exported handler often has no named function declaration:
%% `export const handle = inngest.createFunction(..., async (...) => {})`.
%% Keep calls inside that callback under the exported handler identity.
%% Stop at named functions so nested closures inside an ordinary function
%% retain the existing nearest-function attribution.
exported_factory_handler(Arrow, Src) ->
    case exported_factory_binding(Arrow) of
        {ok, NameNode, HandlerArrow} ->
            case node_within(Arrow, HandlerArrow) of
                true ->
                    {Arity, _Params} = args_shape(HandlerArrow, <<"parameters">>, Src),
                    {ok, to_atom(symbolic_ts:node_text(NameNode, Src)), Arity};
                false -> false
            end;
        false -> false
    end.

exported_factory_binding(Node) ->
    Parent = symbolic_ts:node_parent(Node),
    case symbolic_ts:node_is_null(Parent) of
        true -> false;
        false ->
            case symbolic_ts:node_type(Parent) of
                "function_declaration" -> false;
                "generator_function_declaration" -> false;
                "variable_declarator" -> exported_factory_declarator(Node, Parent);
                _ -> exported_factory_binding(Parent)
            end
    end.

exported_factory_declarator(Node, Declarator) ->
    case symbolic_ts:node_type(Node) of
        "arrow_function" -> exported_factory_past_initializer(Node, Declarator);
        "function_expression" -> exported_factory_past_initializer(Node, Declarator);
        _ ->
            case exported_factory_variable(Declarator) of
                {ok, NameNode, CallNode} ->
                    case sole_factory_arrow(CallNode) of
                        {ok, HandlerArrow} -> {ok, NameNode, HandlerArrow};
                        false -> exported_factory_binding(Declarator)
                    end;
                false -> exported_factory_binding(Declarator)
            end
    end.

%% A bound initializer is a nearer owner than any enclosing factory.
exported_factory_past_initializer(Node, Declarator) ->
    case bound_name_node(Node, Declarator) of
        {ok, _} -> false;
        false -> exported_factory_binding(Declarator)
    end.

exported_factory_variable(Variable) ->
    NameNode = symbolic_ts:node_child_by_field_name(Variable, <<"name">>),
    ValueNode = symbolic_ts:node_child_by_field_name(Variable, <<"value">>),
    Declaration = symbolic_ts:node_parent(Variable),
    Export = symbolic_ts:node_parent(Declaration),
    case {symbolic_ts:node_type(NameNode), symbolic_ts:node_type(ValueNode),
          symbolic_ts:node_type(Export)} of
        {"identifier", "call_expression", "export_statement"} ->
            {ok, NameNode, ValueNode};
        _ -> false
    end.

%% More than one direct arrow argument leaves the handler role ambiguous;
%% do not pick whichever callback appears first in the argument list.
sole_factory_arrow(CallNode) ->
    Arguments = symbolic_ts:node_child_by_field_name(CallNode, <<"arguments">>),
    case symbolic_ts:node_named_child_count(Arguments) of
        Count when is_integer(Count), Count > 0 ->
            Children = [symbolic_ts:node_named_child(Arguments, I)
                || I <- lists:seq(0, Count - 1)],
            case [Child || Child <- Children,
                    symbolic_ts:node_type(Child) =:= "arrow_function"] of
                [Arrow] -> {ok, Arrow};
                _ -> false
            end;
        _ -> false
    end.

node_within(Node, Ancestor) ->
    case same_node(Node, Ancestor) of
        true -> true;
        false ->
            Parent = symbolic_ts:node_parent(Node),
            case symbolic_ts:node_is_null(Parent) of
                true -> false;
                false -> node_within(Parent, Ancestor)
            end
    end.

line(Node) ->
    maps:get(row, symbolic_ts:node_start_point(Node)) + 1.

%% Comment text cleaning: strip `/** */`/`//`/leading `*` syntax and
%% join a run into one line — keeps output one-fact-per-line. Rendered
%% as a binary (ts_extract_text:to_text/1), not an atom — see
%% ts_extract_erlang.erl's identical clean_join/1 for why.
clean_join(Texts) ->
    Lines = lists:flatmap(fun to_lines/1, Texts),
    Cleaned = [clean_line(L) || L <- Lines],
    NonEmpty = [L || L <- Cleaned, L =/= ""],
    to_text(lists:flatten(lists:join(" ", NonEmpty))).

to_lines(Text) when is_binary(Text) -> to_lines(binary_to_list(Text));
to_lines(Text) when is_list(Text) -> string:split(Text, "\n", all).

clean_line(Line) ->
    string:trim(strip_markers(string:trim(Line))).

strip_markers(Line) ->
    L1 = strip_prefix(Line, "/**"),
    L2 = strip_prefix(L1, "*/"),
    L3 = strip_prefix(L2, "//"),
    L4 = strip_prefix(L3, "*"),
    strip_suffix(L4, "*/").

strip_prefix(Str, Prefix) ->
    case string:prefix(Str, Prefix) of
        nomatch -> Str;
        Rest -> string:trim(Rest, leading)
    end.

strip_suffix(Str, Suffix) ->
    case string:prefix(lists:reverse(Str), lists:reverse(Suffix)) of
        nomatch -> Str;
        Rest -> string:trim(lists:reverse(Rest), trailing)
    end.
