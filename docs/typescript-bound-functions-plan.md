# TypeScript: index variable-bound functions

Story: [GitHub issue #14](https://github.com/iwillig/symbolic-tools/issues/14)

## Problem and scope

The TypeScript extractor indexes named function declarations, but it does not emit definitions for arrows or function expressions used as direct initializers of identifier bindings. Calls in those bodies lack the binding's caller identity, so the functions are missing from `search_functions` and `ask` can report the caller list as unknown.

Use the binding name for forms such as `const f = x => helper(x)` and `const f = function inner() { … }`. Include exported and async forms. Leave wrapped initializers, assignment expressions, class methods, and new name-resolution behavior out of scope. Preserve the existing behavior for unbound callbacks and exported factory handlers.

## Implementation checklist

- [x] Review the story and current extractor; agree on the approach.
- [x] In `test/ts_extract_typescript_tests.erl`, add failing tests for sync and async arrows, named and anonymous function expressions, exported bindings, and a bare single parameter. Assert definition name, arity, line, caller identity, and async markers.
- [x] In `src/ts_extract_typescript.erl`, recognize direct arrow and function-expression initializers of identifier bindings. Share binding identity and parameter extraction across `defines/5`, `function_decl/7`, `async_function/4`, and `caller_info/2`. Use the binding's name and definition line, the initializer's parameter shape, and the initializer's source span for `function_decl/7` identity.
- [x] Check nested-function and returned-object-key ownership. Keep the existing exported-factory behavior, including unknown caller identity for ambiguous factory callbacks.
- [x] Add a TypeScript fixture for the issue reproduction. Verify `search_functions "arrowFn"` finds the definition and `test/symbolic_ask_tests.erl` verifies that `which functions call helper/1?` returns `arrowFn/1`, `asyncArrowFn/1`, and `declaredFn/1`. No production search or `ask` changes are needed.
- [x] Keep TypeScript checker lookups on the variable binding. In `src/symbolic_tsgo.erl`, exclude bound initializer spans from the existing function-name lookup; test against TypeScript 7.0.2.
- [x] Update `docs/prolog-schema.md` with the newly indexed forms and their `function_decl/7` kinds.
- [x] Run the focused extractor, search, `ask`, and TypeScript checker tests, then the full EUnit suite.

## Verification results

- Regression tests failed before their fixes and passed afterward.
- Focused EUnit: 117 passed, including real-checker tests with TypeScript 7.0.2.
- Full EUnit: 802 passed with the statistical NLP tier enabled.
- Worktree CLI smoke test: both arrow `defines/5` and `calls/5` queries succeeded, search ranked `arrowFn` first, and `ask` listed all three callers.

## Acceptance criteria

With the issue's four-line fixture, `defines(arrowFn, 1, _, F, 3)` and `defines(asyncArrowFn, 1, _, F, 4)` each succeed. `calls/5` attributes both `helper/1` calls to their arrow bindings, search returns the `arrowFn` definition, and `ask` reports all three callers. Existing extractor and factory-handler regressions stay green.

## Risks

- Bare arrows expose `parameter`, not `parameters`. Check for a missing node before reading it so arity stays correct and extraction does not access a null node.
- `caller_info/2` also supplies ownership for branches, expressions, and returns. Test nested scopes so the fix does not attribute an inner function's facts to the wrong binding.
- A refreshed scan is needed to see the new facts. The per-file cache already includes the extractor BEAM in its version, so a separate cache-format change is not expected.
