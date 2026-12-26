# poetics-swift

The Swift adapter for [Poetics](https://github.com/Pixerate/poetics), which
records why each unit of code exists and changed. This program reads Swift
files and reports their units: functions, types, SwiftUI views and environment
values, with their hashes and the links between them.

You don't run it yourself. Poetics runs it, as described in
[Adapters for other languages](https://github.com/Pixerate/poetics/blob/main/docs/getting-started.md#adapters-for-other-languages).

## Install

```bash
npm install --save-optional @poetics/adapter-swift
```

It holds ready-built programs for macOS and Linux, so you don't need Swift.
Name it in your repository's `.poetics/config.json`:

```json
{
  "version": 1,
  "adapters": [
    { "name": "swift", "command": ["poetics-swift"], "include": ["**/*.swift"] }
  ],
  "include": ["Sources/**/*.swift"]
}
```

### Build it yourself

With Swift 6 (tested with 6.4), run:

```bash
swift build -c release
```

Then put `.build/release/poetics-swift` on your `PATH`.

## What it reads

The rules are Poetics'
[ADR 0026](https://github.com/Pixerate/poetics/blob/main/docs/decisions/0026-swift-units.md).
In short:

- **Units** are the declarations other files can use: functions, methods,
  initialisers, subscripts, computed properties and types that are not
  `private` or `fileprivate`. Stored properties are part of their type,
  and so is the `body` of a SwiftUI view, app or modifier.
- **Names** are Swift's full names, such as `Canvas.draw(_:in:)`. Overloads
  that differ only in types share a name, so they are one unit.
- **`#if` branches** that declare the same thing are one unit.
- **Links** come from syntax alone. One is reported when only one unit can be
  meant; anything else is listed as unresolved, with the reason. Links through
  a build index are not implemented.

## Licence

MIT
