# AGENTS.md

The Swift adapter for [Poetics](https://github.com/Pixerate/poetics). The
contract is that repository's ADR 0025 and `schemas/adapter-*.schema.json`; what
a unit is in Swift is ADR 0026. Change those first if the behaviour should differ.

## Commands

```bash
swift build -c release   # the first build compiles swift-syntax: several minutes
swift test
node --test npm/test/*.test.js   # the npm package's launcher
```

Releases are described in [`RELEASING.md`](RELEASING.md).

The identity gate checks that records survive renames, moves, splits and merges
in real projects. Run it in a Poetics checkout with this build on your `PATH`,
after any change to units, hashes or fingerprints:

```bash
pnpm gate --fetch
pnpm gate --only icecubes
pnpm gate --only alamofire
```

## Where things are

| File | Holds |
| --- | --- |
| `Protocol.swift` | The request and response |
| `Declarations.swift` | Finding declarations in one file |
| `Tree.swift` | Normalised syntax, hashes and fingerprints |
| `Interface.swift` | What callers depend on |
| `Index.swift` | The batch's names, for resolving uses |
| `Uses.swift` | Links from one unit to others |
| `Adapter.swift` | A batch from request to response |

`npm/` is the npm package: a launcher that runs the program built for the machine.

## Rules

- Every change ships with tests. A bug fix has one that fails without it.
- **Hashes are stored in people's repositories.** A change that alters them for
  unchanged code raises `Adapter.rules`; `testHashesStayTheSameBetweenVersions`
  fails to remind you. That includes raising the swift-syntax version.
- The content hash depends on one file only: Poetics also reads files alone, as
  they were at a commit. The interface hash may depend on the whole batch.
- Never guess a link. If more than one unit could be meant, report it as unresolved.
- Resolve names through `NameIndex`, never by scanning the units: a scan for each
  name took 10 seconds on a 367-file app.
- Import `FoundationEssentials`, not all of Foundation, where the two come apart. The rest
  carries Unicode tables that would more than double the Linux programs.
- Commits follow [Conventional Commits](https://www.conventionalcommits.org/).
