#!/usr/bin/env node
import { launch, programFor } from "./launch.js";

const program = programFor(process.platform, process.arch);
if (program instanceof Error) {
  console.error(`poetics-swift: ${program.message}`);
  process.exitCode = 1;
} else {
  process.exitCode = launch(program, process.argv.slice(2));
}
