#!/bin/bash
# Check an on-disk SwiftData upgrade and a full JSON restore. Synthetic data only.
set -euo pipefail
cd "$(dirname "$0")/.."
baseline=7b4fb2a
work=$(mktemp -d "${TMPDIR:-/tmp}/RallyUpgrade.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/old"
for file in Accounts Analysis Archive Capture Categories GroupLedger Intelligence Ledger Workflow; do
    git show "$baseline:Rally/$file.swift" > "$work/old/$file.swift"
done
compiler=(xcrun swiftc -enable-bare-slash-regex -whole-module-optimization -Onone -module-name Wallet)
"${compiler[@]}" "$work"/old/*.swift Tools/CheckUpgrade.swift -o "$work/before"
"$work/before" "$work" seed
sources=(Rally/App/AppContainer.swift)
while IFS= read -r -d '' file; do
    sources+=("$file")
done < <(find Rally/Data Rally/Domain Rally/Shared -name '*.swift' -print0)
"${compiler[@]}" "${sources[@]}" Tools/CheckUpgrade.swift -o "$work/after"
"$work/after" "$work" verify
