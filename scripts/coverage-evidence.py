#!/usr/bin/env python3
"""Produce and independently verify source-bound differential Swift coverage.

Only a clean candidate HEAD may produce evidence. Verification is read-only and
repeats the full-XCTest source proof, Git diff, and every xccov export; a PASS
wrapper or a matching digest alone is never a coverage claim. Invalid or absent
inputs exit nonzero with ``Differential coverage evidence rejected: ...``.
"""

import argparse
import hashlib
import importlib.util
import json
import os
import pathlib
import re
import shlex
import stat
import subprocess
import sys


ROOT = pathlib.Path(__file__).resolve().parent.parent
HEX40 = re.compile(r"[0-9a-f]{40}\Z")
HEX64 = re.compile(r"[0-9a-f]{64}\Z")
HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
EVIDENCE_KEYS = {
    "schemaVersion", "kind", "status", "candidateCommit", "baseCommit",
    "evidenceRunID", "fullXCTestEvidence", "fullXCTestEvidenceSha256",
    "xcresult", "xcresultTreeSha256", "xccovReport", "xccovReportSha256",
    "changedLinesReport", "changedLinesReportSha256", "coveredExecutableLines",
    "executableLines", "percentage",
}
REPORT_KEYS = {"schemaVersion", "candidateCommit", "baseCommit", "evidenceRunID", "files"}
FILE_KEYS = {
    "path", "sourcePath", "changedLines", "executableChangedLines",
    "coveredExecutableChangedLines", "archive", "archiveSha256",
}


class EvidenceError(ValueError):
    """The retained evidence does not prove differential coverage."""


def require(condition, message):
    if not condition:
        raise EvidenceError(message)


def exact_keys(value, keys, label):
    require(type(value) is dict and set(value) == keys, f"{label} fields are missing or unexpected")


def strict_json(raw):
    def unique_pairs(pairs):
        result = {}
        for key, value in pairs:
            require(key not in result, "JSON contains duplicate keys")
            result[key] = value
        return result
    return json.loads(raw, object_pairs_hook=unique_pairs,
                      parse_constant=lambda value: require(False, f"JSON contains {value}"))


def physical(path, directory=False):
    require(path.is_absolute(), "evidence paths must be absolute")
    try:
        mode = path.lstat().st_mode
        require(stat.S_ISDIR(mode) if directory else stat.S_ISREG(mode),
                "evidence path is not a physical file or directory")
        require(not any(parent.is_symlink() for parent in path.parents),
                "evidence path has a symlinked parent")
    except OSError as error:
        raise EvidenceError("evidence path does not exist") from error
    return path


def sha256(raw):
    return hashlib.sha256(raw).hexdigest()


def read_json(path):
    try:
        return strict_json(physical(path).read_text(encoding="utf-8"))
    except (UnicodeError, json.JSONDecodeError) as error:
        raise EvidenceError("evidence attachment is not strict UTF-8 JSON") from error


def write_new(path, raw):
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "wb") as output:
        output.write(raw)


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True) + "\n").encode("utf-8")


def run(arguments, text=False):
    completed = subprocess.run(arguments, capture_output=True, text=text, check=False)
    require(completed.returncode == 0, f"command failed: {arguments[0]} {arguments[1]}")
    return completed.stdout


def git(*arguments, text=False):
    return run(["git", "-C", str(ROOT), *arguments], text=text)


def valid_commit(commit):
    require(type(commit) is str and HEX40.fullmatch(commit) is not None,
            "commit must be a full lowercase SHA-1")
    require(git("cat-file", "-t", commit, text=True).strip() == "commit",
            "commit object is unavailable")


def is_production_swift(path):
    if not isinstance(path, str) or not path.startswith("MacPasteHistory/") or not path.endswith(".swift"):
        return False
    parts = pathlib.PurePosixPath(path).parts
    return len(parts) >= 3 and not any(
        part in {"Tests", "TestSupport", "UITests"} or part.endswith("Tests") for part in parts[1:-1]
    )


def changed_new_line_numbers(patch):
    lines = set()
    in_hunk = False
    old_remaining = 0
    new_remaining = 0
    new_line = 0
    for line in patch.splitlines():
        match = HUNK.match(line)
        if match:
            require(not in_hunk or (old_remaining == 0 and new_remaining == 0),
                    "Git diff hunk line counts are incomplete")
            old_remaining = int(match.group(2)) if match.group(2) is not None else 1
            new_remaining = int(match.group(4)) if match.group(4) is not None else 1
            new_line = int(match.group(3))
            in_hunk = True
            continue
        if not in_hunk:
            require(not line.startswith("@@"), "Git diff hunk header is malformed")
            continue
        if line.startswith("+"):
            lines.add(new_line)
            new_line += 1
            new_remaining -= 1
        elif line.startswith("-"):
            old_remaining -= 1
        elif line.startswith(" "):
            new_line += 1
            new_remaining -= 1
            old_remaining -= 1
        elif line == "\\ No newline at end of file":
            continue
        else:
            raise EvidenceError("Git diff hunk contains an unexpected line")
        require(old_remaining >= 0 and new_remaining >= 0, "Git diff hunk line counts overflow")
    require(not in_hunk or (old_remaining == 0 and new_remaining == 0),
            "Git diff hunk line counts are incomplete")
    return lines


def changed_production_files(base, candidate):
    valid_commit(base)
    valid_commit(candidate)
    require(git("merge-base", base, candidate, text=True).strip() == base,
            "coverage base is not an ancestor of candidate")
    changed = git("diff", "--name-only", "-z", "--no-ext-diff", "--no-renames",
                  "--diff-filter=ACMT", f"{base}...{candidate}", "--", "MacPasteHistory").split(b"\0")
    paths = []
    for raw in changed:
        if not raw:
            continue
        try:
            path = raw.decode("utf-8")
        except UnicodeError as error:
            raise EvidenceError("changed source path is not UTF-8") from error
        if is_production_swift(path):
            paths.append(path)
    require(paths and len(paths) == len(set(paths)), "no unique changed production Swift files")
    result = {}
    for path in sorted(paths):
        entry = git("ls-tree", "-z", candidate, "--", f":(literal){path}")
        require(entry.startswith((b"100644 blob ", b"100755 blob "))
                and entry.endswith(b"\t" + path.encode("utf-8") + b"\0")
                and entry.count(b"\0") == 1,
                "changed Swift source is not a unique regular candidate blob")
        patch = git("diff", "--no-ext-diff", "--no-renames", "--unified=0",
                    f"{base}...{candidate}", "--", f":(literal){path}", text=True)
        require(patch.startswith("diff --git "), "changed source has no Git patch")
        require("Binary files " not in patch, "changed Swift source has a binary Git patch")
        result[path] = changed_new_line_numbers(patch)
    return result


def report_matches_for_path(report, source_path):
    require(type(report) is dict and type(report.get("targets")) is list,
            "xccov report has no targets")
    matches = []
    application_target_count = 0
    for target in report["targets"]:
        require(type(target) is dict and type(target.get("files")) is list,
                "xccov target file list is malformed")
        is_application = isinstance(target.get("buildProductPath"), str) and target[
            "buildProductPath"
        ].endswith("/粘易.app/Contents/MacOS/粘易")
        application_target_count += is_application
        for file in target["files"]:
            if type(file) is dict and file.get("path") == source_path:
                require(is_application, "production source appears in a non-application xccov target")
                matches.append(file)
    require(application_target_count == 1, "xccov report has no unique application target")
    require(len(matches) <= 1, "changed source is ambiguous in xccov report")
    return matches


def report_file_for_path(report, source_path):
    matches = report_matches_for_path(report, source_path)
    require(len(matches) == 1, "changed source is missing in xccov report")
    return matches[0]


def archive_line_sets(archive, source_path):
    require(type(archive) is dict and set(archive) == {source_path}
            and type(archive[source_path]) is list, "xccov archive source path is ambiguous")
    executable = set()
    covered = set()
    seen = set()
    for row in archive[source_path]:
        require(type(row) is dict and type(row.get("line")) is int and row["line"] > 0
                and type(row.get("isExecutable")) is bool, "xccov archive line is malformed")
        line = row["line"]
        require(line not in seen, "xccov archive repeats a source line")
        seen.add(line)
        if row["isExecutable"]:
            count = row.get("executionCount")
            require(type(count) is int and count >= 0, "executable line has no valid execution count")
            executable.add(line)
            if count > 0:
                covered.add(line)
    return executable, covered


def coverage_totals(files):
    covered = sum(len(row["coveredExecutableChangedLines"]) for row in files)
    executable = sum(len(row["executableChangedLines"]) for row in files)
    percentage = covered * 100 / executable if executable else 0.0
    return covered, executable, percentage


def is_coverage_enabled_command(command):
    try:
        tokens = shlex.split(command)
    except (TypeError, ValueError):
        return False
    return sum(tokens[index:index + 2] == ["-enableCodeCoverage", "YES"]
               for index in range(len(tokens) - 1)) == 1 and tokens.count("-enableCodeCoverage") == 1


def full_xctest_module():
    source = ROOT / "scripts/full-xctest-evidence.py"
    spec = importlib.util.spec_from_file_location("full_xctest_evidence", source)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def verified_full_xctest(path, commit):
    raw = physical(path).read_bytes()
    payload = strict_json(raw.decode("utf-8"))
    full = full_xctest_module()
    try:
        full.verify_record(payload, commit)
    except full.EvidenceError as error:
        raise EvidenceError(f"full XCTest source proof failed: {error}") from error
    require(is_coverage_enabled_command(payload["command"]),
            "full XCTest was not run with exact coverage enablement")
    return payload, sha256(raw)


def xccov_export(xcresult, source_path=None):
    arguments = ["/usr/bin/xcrun", "xccov", "view"]
    if source_path is None:
        arguments.extend(["--report", "--json", str(xcresult)])
    else:
        arguments.extend(["--archive", "--file", source_path, "--json", str(xcresult)])
    return run(arguments)


def xccov_archive_or_absent(xcresult, source_path):
    arguments = ["/usr/bin/xcrun", "xccov", "view", "--archive", "--file",
                 source_path, "--json", str(xcresult)]
    completed = subprocess.run(arguments, capture_output=True, check=False)
    if completed.returncode == 0:
        return completed.stdout
    error = completed.stderr.decode("utf-8", errors="replace")
    expected = f"Failed to find coverage lines for {source_path}"
    require("Error Domain=XCCovErrorDomain Code=0" in error and expected in error,
            "xccov archive failed for a reason other than absent coverage lines")
    return None


def app_target_covers_source(candidate, path):
    require(is_production_swift(path), "source is outside the production Swift tree")
    project = git("show", f"{candidate}:project.yml", text=True)
    start = project.find("\n  MacPasteHistory:\n")
    require(start >= 0, "candidate project has no application target")
    end = project.find("\n  MacPasteHistoryTests:\n", start)
    target = project[start:end if end >= 0 else None]
    require(re.search(r"(?m)^    sources:\n      - path: MacPasteHistory$", target) is not None,
            "candidate application target does not include production Swift tree")


def is_declaration_only_model(path, source):
    if not path.startswith("MacPasteHistory/Models/") or not path.endswith(".swift"):
        return False
    patterns = (
        r"import [A-Za-z_][A-Za-z0-9_.]*",
        r"(?:enum|struct) [A-Za-z_][A-Za-z0-9_]*(?:\s*:\s*[^{}]+)?\s*\{",
        r"case [A-Za-z_][A-Za-z0-9_]*(?:\([^{}]*\))?",
        r"let [A-Za-z_][A-Za-z0-9_]*\s*:\s*[A-Za-z0-9_?<>., :]+",
        r"static let [A-Za-z_][A-Za-z0-9_]*\s*=\s*\d+",
        r"}",
    )
    meaningful = [line.strip() for line in source.splitlines()
                  if line.strip() and not line.lstrip().startswith("//")]
    return bool(meaningful) and all(
        any(re.fullmatch(pattern, line) is not None for pattern in patterns) for line in meaningful
    )


def verify_report_file_counts(file, executable, covered):
    require(type(file.get("executableLines")) is int and file["executableLines"] >= len(executable)
            and type(file.get("coveredLines")) is int and file["coveredLines"] >= len(covered)
            and file["coveredLines"] <= file["executableLines"],
            "xccov per-file report and line archive disagree")


def make_file_row(path, changed, xccov_report, xcresult, directory, write, candidate):
    source_path = str(ROOT / path)
    matches = report_matches_for_path(xccov_report, source_path)
    archive_path = directory / "archives" / (sha256(path.encode("utf-8")) + ".json")
    exported = xccov_archive_or_absent(xcresult, source_path)
    if not matches:
        require(exported is None, "source is absent from xccov report but present in line archive")
        app_target_covers_source(candidate, path)
        source = git("show", f"{candidate}:{path}", text=True)
        require(is_declaration_only_model(path, source),
                "source missing from xccov is not a declaration-only application model")
        require(not archive_path.exists() and not archive_path.is_symlink(),
                "source with no xccov lines unexpectedly has a retained archive")
        return {
            "path": path, "sourcePath": source_path, "changedLines": sorted(changed),
            "executableChangedLines": [], "coveredExecutableChangedLines": [],
            "archive": None, "archiveSha256": None,
        }
    require(exported is not None, "source in xccov report has no line archive")
    if write:
        write_new(archive_path, exported)
    else:
        require(physical(archive_path).read_bytes() == exported,
                "retained per-file archive differs from a fresh xccov export")
    archive = strict_json(exported.decode("utf-8"))
    executable, covered = archive_line_sets(archive, source_path)
    verify_report_file_counts(matches[0], executable, covered)
    changed_executable = changed & executable
    return {
        "path": path, "sourcePath": source_path, "changedLines": sorted(changed),
        "executableChangedLines": sorted(changed_executable),
        "coveredExecutableChangedLines": sorted(changed_executable & covered),
        "archive": str(archive_path), "archiveSha256": sha256(exported),
    }


def calculate(directory, base, candidate, xcresult, report_raw, write):
    report = strict_json(report_raw.decode("utf-8"))
    changed = changed_production_files(base, candidate)
    files = [make_file_row(path, lines, report, xcresult, directory, write, candidate)
             for path, lines in changed.items()]
    covered, executable, percentage = coverage_totals(files)
    require(executable > 0, "changed production Swift has no executable lines")
    require(covered * 100 >= executable * 80, "differential coverage is below 80 percent")
    return files, covered, executable, percentage


def require_clean_candidate(commit):
    require(git("rev-parse", "HEAD", text=True).strip() == commit,
            "producer requires candidate at HEAD")
    require(not git("status", "--porcelain", "--untracked-files=all"),
            "producer requires a clean source checkout")


def prepare_new_directory(directory):
    require(directory.is_absolute() and not directory.exists() and not directory.is_symlink(),
            "output must be a new absolute directory")
    physical(directory.parent, directory=True)
    require(ROOT not in directory.parents and directory != ROOT,
            "coverage evidence must stay outside the source repository")
    directory.mkdir(mode=0o700)
    (directory / "archives").mkdir(mode=0o700)


def produce(directory, candidate, base, full_path):
    valid_commit(candidate)
    require_clean_candidate(candidate)
    full, full_digest = verified_full_xctest(full_path, candidate)
    xcresult = physical(pathlib.Path(full["xcresult"]), directory=True)
    prepare_new_directory(directory)
    report_raw = xccov_export(xcresult)
    report_path = directory / "xccov-report.json"
    write_new(report_path, report_raw)
    files, covered, executable, percentage = calculate(
        directory, base, candidate, xcresult, report_raw, write=True,
    )
    changed_report = {
        "schemaVersion": 1, "candidateCommit": candidate, "baseCommit": base,
        "evidenceRunID": full["evidenceRunID"], "files": files,
    }
    changed_raw = json_bytes(changed_report)
    changed_path = directory / "changed-lines-report.json"
    write_new(changed_path, changed_raw)
    evidence = {
        "schemaVersion": 1, "kind": "differential-coverage", "status": "PASS",
        "candidateCommit": candidate, "baseCommit": base,
        "evidenceRunID": full["evidenceRunID"],
        "fullXCTestEvidence": str(full_path), "fullXCTestEvidenceSha256": full_digest,
        "xcresult": str(xcresult), "xcresultTreeSha256": full["xcresultTreeSha256"],
        "xccovReport": str(report_path), "xccovReportSha256": sha256(report_raw),
        "changedLinesReport": str(changed_path), "changedLinesReportSha256": sha256(changed_raw),
        "coveredExecutableLines": covered, "executableLines": executable,
        "percentage": percentage,
    }
    output = directory / "coverage-evidence.json"
    write_new(output, json_bytes(evidence))
    verify(output, candidate)
    return output


def verify(evidence_path, candidate, expected_base=None):
    valid_commit(candidate)
    record = read_json(evidence_path)
    exact_keys(record, EVIDENCE_KEYS, "coverage evidence")
    require(record["schemaVersion"] == 1 and record["kind"] == "differential-coverage"
            and record["status"] == "PASS" and record["candidateCommit"] == candidate,
            "coverage evidence identity differs from candidate")
    base = record["baseCommit"]
    valid_commit(base)
    if expected_base is not None:
        valid_commit(expected_base)
        require(base == expected_base, "coverage evidence base commit differs from expected release baseline")
    full_path = pathlib.Path(record["fullXCTestEvidence"])
    full, full_digest = verified_full_xctest(full_path, candidate)
    require(record["fullXCTestEvidenceSha256"] == full_digest
            and record["evidenceRunID"] == full["evidenceRunID"]
            and record["xcresult"] == full["xcresult"]
            and record["xcresultTreeSha256"] == full["xcresultTreeSha256"],
            "coverage run is not the verified full XCTest run")
    xcresult = physical(pathlib.Path(full["xcresult"]), directory=True)
    directory = physical(evidence_path.parent, directory=True)
    report_path = directory / "xccov-report.json"
    require(record["xccovReport"] == str(report_path), "xccov report path is not canonical")
    report_raw = physical(report_path).read_bytes()
    require(record["xccovReportSha256"] == sha256(report_raw)
            and report_raw == xccov_export(xcresult),
            "xccov report differs from a fresh export")
    changed_path = directory / "changed-lines-report.json"
    require(record["changedLinesReport"] == str(changed_path),
            "changed-lines report path is not canonical")
    changed_raw = physical(changed_path).read_bytes()
    require(record["changedLinesReportSha256"] == sha256(changed_raw),
            "changed-lines report digest differs")
    changed_report = strict_json(changed_raw.decode("utf-8"))
    exact_keys(changed_report, REPORT_KEYS, "changed-lines report")
    files, covered, executable, percentage = calculate(
        directory, base, candidate, xcresult, report_raw, write=False,
    )
    expected_report = {
        "schemaVersion": 1, "candidateCommit": candidate, "baseCommit": base,
        "evidenceRunID": full["evidenceRunID"], "files": files,
    }
    require(changed_report == expected_report, "changed-lines report differs from recomputed Git and xccov lines")
    require(type(record["coveredExecutableLines"]) is int
            and type(record["executableLines"]) is int
            and type(record["percentage"]) in (int, float)
            and record["coveredExecutableLines"] == covered
            and record["executableLines"] == executable
            and abs(record["percentage"] - percentage) <= 0.000001,
            "coverage totals differ from recomputed source lines")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    producer = sub.add_parser("produce")
    producer.add_argument("--evidence-dir", required=True, type=pathlib.Path)
    producer.add_argument("--candidate-commit", required=True)
    producer.add_argument("--base-commit", required=True)
    producer.add_argument("--full-xctest-evidence", required=True, type=pathlib.Path)
    verifier = sub.add_parser("verify")
    verifier.add_argument("evidence_json", type=pathlib.Path)
    verifier.add_argument("candidate_commit")
    verifier.add_argument("--expected-base-commit", default=None)
    args = parser.parse_args()
    try:
        if args.command == "produce":
            output = produce(args.evidence_dir, args.candidate_commit,
                             args.base_commit, args.full_xctest_evidence)
            print(f"PASS: source-bound differential coverage evidence at {output}")
        else:
            verify(args.evidence_json, args.candidate_commit, args.expected_base_commit)
            print("PASS: differential coverage is source-bound and at least 80 percent")
    except (EvidenceError, OSError, UnicodeError, json.JSONDecodeError, subprocess.CalledProcessError,
            TypeError, KeyError, IndexError) as error:
        raise SystemExit(f"Differential coverage evidence rejected: {error}") from error


if __name__ == "__main__":
    main()
