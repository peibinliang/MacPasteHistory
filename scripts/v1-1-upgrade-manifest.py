#!/usr/bin/env python3
import hashlib
import json
import pathlib
import sys

verify = len(sys.argv) == 7 and sys.argv[1] == "--verify"
if (verify and len(sys.argv) != 7) or (not verify and len(sys.argv) != 6):
    raise SystemExit("usage: v1-1-upgrade-manifest.py [--verify] DIRECTORY COMMIT RUN_ID SOURCE_TREE OUTPUT")
offset = 2 if verify else 1
root = pathlib.Path(sys.argv[offset]).resolve(strict=True)
commit, run_id = sys.argv[offset + 1], sys.argv[offset + 2]
source_tree = sys.argv[offset + 3]
output = pathlib.Path(sys.argv[offset + 4])
expected = {
    "baseline.sha256", "cleanup-ownership-attestation.json", "database-health.plist", "focused-upgrade-tests.xcresult",
    "reopen-summary.plist", "rollback-retry-summary.plist",
    "supported-capability-summary.plist", "unavailable-capability-summary.plist",
    "upgrade-evidence.plist",
}

def digest(path):
    hasher = hashlib.sha256()
    if path.is_symlink():
        raise SystemExit(f"symlink forbidden in evidence: {path}")
    if path.is_file():
        hasher.update(path.read_bytes())
        return hasher.hexdigest()
    if not path.is_dir():
        raise SystemExit(f"non-regular artifact: {path}")
    for child in sorted(path.rglob("*")):
        if child.is_symlink():
            raise SystemExit(f"symlink forbidden in evidence tree: {child}")
        if child.is_file():
            relative = child.relative_to(path).as_posix().encode()
            hasher.update(len(relative).to_bytes(8, "big")); hasher.update(relative)
            data = child.read_bytes()
            hasher.update(len(data).to_bytes(8, "big")); hasher.update(data)
        elif not child.is_dir():
            raise SystemExit(f"non-regular tree entry: {child}")
    return hasher.hexdigest()

present = {child.name for child in root.iterdir() if child.name != ".upgrade-evidence-produced"}
allowed = expected | ({".upgrade-evidence-test-fixture"} if ".upgrade-evidence-test-fixture" in present else set())
if present != allowed:
    raise SystemExit(f"non-canonical evidence file set: {sorted(present ^ allowed)}")
artifacts = {name: digest(root / name) for name in sorted(expected)}
value = {"artifacts": artifacts, "candidateCommit": commit, "format": 3, "runID": run_id, "sourceTree": source_tree}
canonical = json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n"
if verify:
    if output.is_symlink() or not output.is_file() or output.read_text(encoding="utf-8") != canonical:
        raise SystemExit("producer marker is missing, non-canonical, or does not match artifact bytes")
else:
    output.write_text(canonical, encoding="utf-8")
