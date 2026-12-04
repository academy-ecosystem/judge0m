#!/usr/bin/env python3
"""Check the exact accepted Ruby dependency resolution against OSV."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import urllib.request

LOCK_SHA = 'b7dbc8910043c3c71101d015a4820137cbb589c9b1ff5fa381672c3bc5c9e77b'

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('lockfile', type=Path)
    parser.add_argument('report', type=Path)
    args = parser.parse_args()
    if hashlib.sha256(args.lockfile.read_bytes()).hexdigest() != LOCK_SHA:
        raise SystemExit('unexpected lockfile digest')
    # Bundler parses platform variants; OSV expects the underlying gem version.
    program = 'gem "bundler", "2.6.9"; require "bundler"; abort "unexpected Bundler version" unless Bundler::VERSION == "2.6.9"; require "json"; p = Bundler::LockfileParser.new(File.read(ARGV[0])); puts JSON.generate(p.specs.map { |s| [s.name, s.version.to_s] }.uniq.sort)'
    packages = json.loads(subprocess.check_output(['ruby', '-e', program, str(args.lockfile)]))
    if not packages or len(packages) > 500:
        raise SystemExit('unexpected dependency count')
    queries = [{'package': {'ecosystem': 'RubyGems', 'name': name}, 'version': version}
               for name, version in packages]
    # Fail on network errors, malformed replies, or incomplete coverage.
    req = urllib.request.Request('https://api.osv.dev/v1/querybatch',
        data=json.dumps({'queries': queries}).encode(),
        headers={'Content-Type': 'application/json'}, method='POST')
    with urllib.request.urlopen(req, timeout=60) as response:
        raw = response.read(2*1024*1024+1)
    if len(raw) > 2*1024*1024:
        raise SystemExit('oversized advisory response')
    results = json.loads(raw)['results']
    if not isinstance(results, list) or len(results) != len(packages):
        raise SystemExit('incomplete advisory results')
    findings = []
    for (name, version), result in zip(packages, results):
        if not isinstance(result, dict) or result.get('next_page_token') or 'error' in result:
            raise SystemExit('incomplete or erroneous package result')
        vulns = result.get('vulns', [])
        if not isinstance(vulns, list):
            raise SystemExit('invalid advisory result')
        for vuln in vulns:
            findings.append({'package': name, 'version': version, 'id': vuln['id']})
    report = {'source': 'https://api.osv.dev/v1/querybatch',
              'lockfile_sha256': LOCK_SHA, 'packages_checked': len(packages),
              'findings': findings, 'scope': 'RubyGems only; not OS, Ruby runtime or native libraries'}
    with args.report.open('x') as out:
        json.dump(report, out, indent=2)
    print(f'OSV: {len(packages)} unique gem/version pairs; {len(findings)} advisory matches', flush=True)
    for finding in findings:
        print(f'{finding["package"]} {finding["version"]}: {finding["id"]}', flush=True)
    if findings:
        raise SystemExit('review advisory matches before promoting candidate')

if __name__ == '__main__':
    main()
