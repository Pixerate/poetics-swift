import assert from "node:assert/strict";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import { launch, programFor } from "../bin/launch.js";

const native = `${mkdtempSync(join(tmpdir(), "poetics-swift-"))}/`;
after(() => rmSync(native, { recursive: true }));
const add = (name, script) => {
  mkdirSync(join(native, name), { recursive: true });
  const program = join(native, name, "poetics-swift");
  writeFileSync(program, `#!/bin/sh\n${script}\n`);
  chmodSync(program, 0o755);
  return program;
};

test("finds the program for each supported platform", () => {
  const [mac, x64, arm64] = ["darwin", "linux-x64", "linux-arm64"].map((name) => add(name, "exit 0"));
  assert.equal(programFor("darwin", "arm64", native), mac);
  assert.equal(programFor("darwin", "x64", native), mac);
  assert.equal(programFor("linux", "x64", native), x64);
  assert.equal(programFor("linux", "arm64", native), arm64);
});

test("says when there is none, and how to build it", () => {
  for (const [platform, arch] of [["win32", "x64"], ["linux", "s390x"]]) {
    const error = programFor(platform, arch, native);
    assert.ok(error instanceof Error);
    assert.match(error.message, new RegExp(`${platform} ${arch}.*Build it from source`));
  }
});

test("passes the exit code on, and fails when the program is stopped or cannot start", () => {
  assert.equal(launch(add("three", "exit 3"), [], "ignore"), 3);
  assert.equal(launch(add("args", '[ "$1" = "--version" ]'), ["--version"], "ignore"), 0);
  assert.equal(launch(add("killed", "kill -9 $$"), [], "ignore"), 1);
  assert.equal(launch(join(native, "missing"), [], "ignore"), 1);
});

test("the package and the program have the same version", () => {
  const { version } = JSON.parse(readFileSync(new URL("../package.json", import.meta.url), "utf8"));
  const source = readFileSync(new URL("../../Sources/PoeticsSwiftCore/Adapter.swift", import.meta.url), "utf8");
  assert.equal(source.match(/static let version = "(.+)"/)[1], version);
});
