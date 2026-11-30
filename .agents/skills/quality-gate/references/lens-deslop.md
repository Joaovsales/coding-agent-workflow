# Lens: `deslop` — AI anti-patterns

**Question**: "Does this code contain AI behavioral artifacts?" — hedge words, filler, over-engineering.

Tag every finding from this lens `(lens: deslop)`. **Iron law: deletion over rewriting.**

**Keep these comments, whatever their length or shape:** an interface comment (what a function, class or field promises its callers), and a comment stating a decision or a hidden assumption (why this way, what the code silently relies on). A comment that **contradicts the code beside it** is a finding, never a silent deletion or rewording: one of the two is wrong, and only the author knows which.

**Never propose deleting `TODO`, `FIXME`, or `TODO(shortcut):` markers.** They record a known limitation and its upgrade path. A deliberate shortcut is not slop.

## Hedge words in comments
Comments with "should", "might", "probably", "seems to", "basically", "essentially" → delete, or rewrite as one declarative statement.

## Restating-the-code comments
```
// Set the user name
user.name = name;
```
→ Delete. The code is the documentation.

## Over-documented simple functions
A docstring longer than the body of a trivial function (getter, setter, one-liner) → delete the docstring.

## Obvious type annotations
```typescript
const name: string = "hello";  // type is self-evident
```
→ Remove the annotation and let inference work.

## Impossible-case error handling
Guards on internal values the caller already validated → delete. Validation stays only at system boundaries (user input, API responses, file I/O).

## Filler abstractions
- Wrapper functions that just call another with the same arguments.
- Manager, Handler or Helper classes with one method.
→ Inline and delete.

## Verbose logging
Entry and exit logging for short functions → remove. Keep only surprising states, errors and branch decisions.

## Passthrough catch blocks
```javascript
try { doThing(); } catch (e) { throw e; }  // passthrough
```
→ Remove entirely.

A removal this lens proposes counts toward the output's `Lean:` line.
