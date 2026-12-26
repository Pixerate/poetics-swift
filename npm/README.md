# @poetics/adapter-swift

The Swift adapter for [Poetics](https://github.com/Pixerate/poetics), which
records why each unit of code exists and changed. It holds ready-built
programs, so you don't need Swift installed to use it.

```bash
npm install --save-optional @poetics/adapter-swift
```

Then name it in `.poetics/config.json`:

```json
{
  "adapters": [
    { "name": "swift", "command": ["poetics-swift"], "include": ["**/*.swift"] }
  ],
  "include": ["Sources/**/*.swift"]
}
```

It runs on macOS 13 or later (Apple silicon and Intel) and on Linux (x64 and
arm64) with glibc 2.34 or later, which includes Ubuntu 22.04, Debian 12 and
RHEL 9. Alpine and Windows are not supported; there,
[build it from source](https://github.com/Pixerate/poetics-swift#build-it-yourself).
