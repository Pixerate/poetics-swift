# Releasing

To release, change the version in both `npm/package.json` and `Adapter.version`
in `Sources/PoeticsSwiftCore/Adapter.swift` (a test keeps them the same), and
merge to `main`. The Release workflow then:

1. builds the program for macOS and for Linux on x64 and arm64;
2. packs them as `@poetics/adapter-swift` and tries that package on each;
3. creates the GitHub release `v<version>` with the package attached;
4. publishes that same file to npm.

A push that leaves the version alone releases nothing. If publishing fails, fix
the cause and run the workflow by hand: it publishes the package already
attached to the release.

## The first version

npm only lets CI publish a package that already exists, so the first version is
published by hand, once, from the file attached to the release:

```bash
npm publish https://github.com/Pixerate/poetics-swift/releases/download/v0.1.0/poetics-adapter-swift-0.1.0.tgz --access public
```

Then, on npmjs.com, open the package's Settings → Trusted publishing → GitHub
Actions, and enter organisation `Pixerate`, repository `poetics-swift` and
workflow `release.yml`. Later versions need nothing by hand.
