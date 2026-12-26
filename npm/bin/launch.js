// Runs the program built for this machine, passing its input, output and exit status straight through.
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";

/** Where the program for a platform is, or an Error saying why there is none. */
export function programFor(platform, arch, native = fileURLToPath(new URL("../native/", import.meta.url))) {
  // macOS has one program for both kinds of processor.
  const name = platform === "darwin" ? "darwin" : `${platform}-${arch}`;
  const program = `${native}${name}/poetics-swift`;
  if (["darwin", "linux-x64", "linux-arm64"].includes(name) && existsSync(program)) return program;
  return new Error(`there is no build for ${platform} ${arch}. Build it from source: https://github.com/Pixerate/poetics-swift#build-it-yourself`);
}

/** Runs `program` and returns the exit code to finish with. */
export function launch(program, args, stdio = "inherit") {
  const result = spawnSync(program, args, { stdio });
  if (result.error) {
    // On a system without glibc, the kernel reports the program itself as missing.
    const hint = result.error.code === "ENOENT" ? ", which usually means this Linux has no glibc (Alpine, for example)" : "";
    console.error(`poetics-swift: could not run ${program}: ${result.error.message}${hint}`);
    return 1;
  }
  if (result.signal) {
    console.error(`poetics-swift: stopped by ${result.signal}`);
    return 1;
  }
  return result.status;
}
