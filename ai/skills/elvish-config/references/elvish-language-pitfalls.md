# Elvish language pitfalls (0.22.0-dev)

Minimal repros for the traps in SKILL.md, plus notes on what the stdlib actually offers.
All snippets were executed with the user's `/usr/local/bin/elvish`.

## List construction: `@` splices, `[...]` is a value

```elvish
var base = 'https://dl.elv.sh/linux-amd64'
var @bad  = [$base]        # -> [[url]]  one element that is a list
var good  = [$base]        # -> [url]    (no @)
for b $bad { put (count $b) }   # 1  — b is the list
for b $good { put (count $b) }  # 29 — b is the string
```

Consequence: `put "x"$list` and `"GET "$b'/'$art` fail with
`cannot concatenate string and list`. When a debug print of a loop variable shows `[...]`, the
container was built with `@`.

## Streams splice in argument position

`str:split`, `re:find` and `keys` return **streams**, and `(cmd)` in argument position splices
all values into the argument list:

```elvish
var hdr = (curl -sSIL $url | slurp)
each {|l| ... } (str:split "\n" $hdr)   # arity mismatch: 11 values for a 2-value fn
var @lines = (str:split "\n" $hdr)
each {|l| ... } $lines                   # correct
```

Assignment (`var @x = (...)`) is the only place a stream becomes a list without ceremony.
`each` itself takes `$fn $list` — exactly one list argument.

## Strings, interpolation and types

`$(` is shell syntax, not elvish — it is a parse error, not a runtime one:

```elvish
fail "downloaded only "$(to-string $sz)" bytes"   # Parse error: should be variable name
fail "downloaded only "(to-string $sz)" bytes"   # correct: parenthesised call, no $
```

There is no `typeof`: calling it makes elvish try to exec a command of that name
(`exec: "typeof": executable file not found`). Use `kind-of`, which returns `map`, `list`,
`string`, `number`, `bool`, `nil`. JSON is a common reason to need it, and a parsed document is a **map or a list depending on the
endpoint** (`/releases/latest` → map, `/releases` → list). Guard for both — coercing everything
that is not a map to `[]` silently discards list responses, which then look like an empty API:

```elvish
var k = (kind-of $m)
if (not (or (eq $k 'map') (eq $k 'list'))) { set m = [] }
```

## Regex results

```elvish
var @m = (re:find '(?m)^HTTP/[0-9.]+ ([1-9][0-9][0-9])' $hdr)
put $m[(- (count $m) 1)][groups][1][text]   # last match; $m[-1] is rejected
re:replace $pattern $template $string        # pattern first, replacement may be ''
```

`re:find` yields **zero values** on a miss, not `[]`, so the un-splatted assignment is arity-fatal:

```elvish
var m  = (re:find 'nope' 'abc')   # arity mismatch: assignment right-hand-side must be 1 value,
                                  # but is 0 values
var @m = (re:find 'nope' 'abc')   # -> []
```

That fires inside any loop that scans names where most candidates do not match, so `var @m = …`
is the default form for `re:find`; test with `(not-eq $m [])`.

`re:replace` templates use Go's `$1`, which must be single-quoted in elvish (`'$1'`) or the shell
tries to interpolate a variable. There is no `str:slice`; truncation is `re:find '^(.{12})'`.

## Function signatures: no optional positional arguments

`|in? name?|` is bash/zsh syntax and does not parse — elvish reports
`argument name must be string literal` plus `duplicate argument name ''`. Elvish has required
positionals, `&options`, and a single variadic `@args`:

```elvish
fn f {|@args|
	if (!= (count $args) 2) { echo 'usage: f <content> <name>'; return }
	put $args[0] $args[1]
}
```

Validate the count yourself: it turns the bare call into usage text instead of an arity exception
with a stack trace, and it also catches the unquoted multi-word argument (3+ values land in
`$args`).

## Errors, control flow and exceptions

```elvish
try { fail "boom" } catch e { put (to-string $e) }   # e is an exception object
```

- `"err "$e` → `cannot concatenate string and exception`.
- `break` / `continue` inside `try` are raised as flow exceptions and are caught by the enclosing
  `catch`; the loop then reports a bogus failure. Structure the loop as
  `for b $list { if $done { break } ... try { ... set done = $true } catch e { ... } }`.
- A failing external command inside `(...)` raises, so wrap probes in `try` and default the result
  map (
  `var r = [&code='000' &lmt='']`).

## Loops

There is no `foreach`: `foreach x $list { … }` parses as a call to a *command* named `foreach`, and
the body then dies with `variable $x not found`. Use `each {|x| … } $list` or `for x $list { … }`.

## JSON


`from-json` takes **no arguments** — it is a filter reading stdin, like `slurp`:

```elvish
var bad  = (from-json $text)           # arity mismatch: arguments must be 0, but is 1
var good = (put $text | from-json)     # or pipe the producer straight in
var m    = (gh api repos/o/r/releases/latest | from-json)
```

A rate-limit reply parses into a map holding only `message`, so index `tag_name` only after
`has-key $m tag_name` — otherwise you get `no such key: tag_name`.

## Existence checks and module surface

The `cmds` module's `cmds:is-path` returned `$false` for `/usr/local/bin/elvish` (an existing
file); `path:is-regular`, `path:is-dir`, `has-external` and `os:stat` behave as expected. Prefer
the stdlib.

`str:` in this build has: `split contains contains-any count fields from-codepoints from-utf8-bytes
has-prefix has-suffix index index-any join last-index replace repeat title to-codepoints to-lower
to-title to-upper to-utf8-bytes trim trim-left trim-prefix trim-right trim-space compare equal-fold`
— no `slice`, no `len` (use `count`).

## Running code outside the interactive shell

- `source` is not an elvish command; `eval (slurp < f)` runs in a **fresh scope** so `fn`
  definitions do not escape. Concatenate files to test a block plus a call.
- `edit:` (`edit:abbr`, `edit:command-abbr`, `edit:current-command`, `edit:insert:binding`) is only
  bound in an interactive session. `elvish -compileonly aliases.elv` therefore reports every
  `edit:` line as an unknown variable — expected noise, not a syntax error.
- `which` (builtin) resolves a command path; `has-external` tests PATH membership.
