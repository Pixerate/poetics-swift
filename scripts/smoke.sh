#!/bin/bash
# Installs a packed package into an empty project and has it answer a request, as Poetics would.
# Usage: scripts/smoke.sh <package.tgz>
set -euo pipefail
package=$(realpath "$1")
project=$(mktemp -d)
cd "$project"
npm init --yes > /dev/null
npm install --no-audit --no-fund "$package"
version=$(node -p 'require("./node_modules/@poetics/adapter-swift/package.json").version')
[ "$(npx --no-install poetics-swift --version)" = "$version" ]
echo '{"protocol":1,"root":"/","files":[{"path":"A.swift","text":"/// Greets.\nfunc a() {}"}]}' | npx --no-install poetics-swift > response.json
node -e '
  const [unit] = JSON.parse(require("fs").readFileSync("response.json", "utf8")).files[0].units;
  require("assert").deepStrictEqual([unit.key, unit.docs], ["A.swift#a()", "Greets."]);
'
echo "poetics-swift $version works on $(uname -sm)"
