#!/usr/bin/env python3
"""Scan tracked files and full git history for secrets.

Usage: scripts/scan-secrets.py [--selftest]
Exit 0 when clean, 1 on findings, 2 on usage or git errors.
"""
import math
import re
import subprocess
import sys

PATTERNS = [
    ("Private key block", re.compile(r"-----BEGIN (?:RSA |EC |OPENSSH |PGP |ENCRYPTED )?PRIVATE KEY")),
    ("GitHub token", re.compile(r"gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,}")),
    ("Linear API key", re.compile(r"lin_api_[A-Za-z0-9]{32,}")),
    ("Slack token", re.compile(r"xox[baprs]-[A-Za-z0-9-]{10,}")),
    ("AWS access key", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b")),
    ("Anthropic key", re.compile(r"sk-ant-[A-Za-z0-9_-]{20,}")),
    ("OpenAI-style key", re.compile(r"\bsk-[A-Za-z0-9]{20,}\b")),
    ("Google API key", re.compile(r"AIza[0-9A-Za-z_-]{35}")),
    ("JWT", re.compile(r"eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}")),
    ("Generic assignment", re.compile(
        r"(?i)(?:api[_-]?key|secret|token|password|passwd)\s*[:=]\s*[\"'][^\"'\s]{10,}[\"']")),
]
TOKEN = re.compile(r"[A-Za-z0-9_-]{32,}")
ENTROPY_FLOOR = 4.2


def entropy(text):
    counts = {}
    for ch in text:
        counts[ch] = counts.get(ch, 0) + 1
    return -sum(n / len(text) * math.log2(n / len(text)) for n in counts.values())


def redact(match):
    return match[:6] + "…" if len(match) > 6 else "…"


def scan_text(text, where):
    findings = []
    for number, line in enumerate(text.splitlines(), 1):
        for name, pattern in PATTERNS:
            for hit in pattern.finditer(line):
                findings.append(f"{where}:{number}: {name}: {redact(hit.group(0))}")
        for hit in TOKEN.finditer(line):
            word = hit.group(0)
            if not any(ch.isdigit() for ch in word) or entropy(word) < ENTROPY_FLOOR:
                continue
            findings.append(f"{where}:{number}: high-entropy string: {redact(word)}")
    return findings


def scan_blob(sha, where):
    raw = subprocess.run(["git", "cat-file", "blob", sha], capture_output=True).stdout
    if b"\0" in raw[:8000]:
        return []
    return scan_text(raw.decode("utf-8", "replace"), where)


def git(*args):
    result = subprocess.run(["git", *args], capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout


def selftest():
    samples = {
        "GitHub token": "ghp_" + "a" * 36,
        "Linear API key": "lin_api_" + "b" * 40,
        "AWS access key": "AKIA" + "C" * 16,
        "Anthropic key": "sk-ant-" + "d" * 30,
        "JWT": "eyJ" + "e" * 10 + "." + "f" * 12 + "." + "g" * 12,
        "Generic assignment": 'password = "' + "h" * 16 + '"',
    }
    missed = [kind for kind, sample in samples.items() if not scan_text(sample, "selftest")]
    clean = scan_text('password = "short"\nsha = ' + "0" * 40 + "\nplain code here", "selftest")
    if missed or clean:
        sys.exit(f"selftest failed: missed={missed} false-positives={clean}")
    print("selftest passed")


def main():
    if "--selftest" in sys.argv:
        selftest()
        return
    findings = []
    for path in git("ls-files", "--cached", "--others", "--exclude-standard").splitlines():
        try:
            with open(path, "rb") as handle:
                raw = handle.read()
        except OSError:
            continue
        if b"\0" in raw[:8000]:
            continue
        findings += scan_text(raw.decode("utf-8", "replace"), path)
    seen = set()
    for line in git("rev-list", "--objects", "--all").splitlines():
        sha, _, path = line.partition(" ")
        if not sha or sha in seen:
            continue
        seen.add(sha)
        findings += scan_blob(sha, f"history:{path or sha}")
    for finding in findings:
        print(finding)
    print(f"scanned {len(seen)} historical blobs; {len(findings)} finding(s)")
    sys.exit(1 if findings else 0)


main()
