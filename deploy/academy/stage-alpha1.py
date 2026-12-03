#!/usr/bin/env python3
"""Build a closed-admission Alpha 1 staging package from the accepted revision."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

REVISION = '2c0e22905b4c54fbd47d3aa5c369368ee86ce460'
ARTIFACT_SHA = 'b4cbe874cf3c6669bda67b3328ffaf521e11f7dae24a83f475e3c4b14799ac9b'
GEMFILE_SHA = 'b97c4c223949bb1da4a57c6759ba29f5537d1cdb76a017ca222d8cebc323d526'
LOCK_SHA = 'b7dbc8910043c3c71101d015a4820137cbb589c9b1ff5fa381672c3bc5c9e77b'
NAMES = {'Gemfile.academy.lock', 'acceptance-source-revision.txt', 'acceptance-dependencies.sha256'}

def require(condition, message):
    if not condition:
        raise ValueError(message)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def git(repo, *args):
    return subprocess.check_output(['git', '-C', str(repo), *args])

def verify(repo, artifact):
    require(artifact.stat().st_size <= 1024 * 1024, 'oversized artifact')
    require(sha(artifact.read_bytes()) == ARTIFACT_SHA, 'artifact archive digest mismatch')
    with zipfile.ZipFile(artifact) as z:
        require(len(z.namelist()) == 3 and set(z.namelist()) == NAMES, 'unexpected artifact entries')
        require(all(i.file_size <= 65536 for i in z.infolist()), 'oversized artifact member')
        require(z.read('acceptance-source-revision.txt').decode().strip() == REVISION, 'revision mismatch')
        manifest = z.read('acceptance-dependencies.sha256').decode()
        require(manifest == f'{GEMFILE_SHA}  Gemfile.academy\n{LOCK_SHA}  Gemfile.academy.lock\n', 'unexpected checksum manifest')
        lock = z.read('Gemfile.academy.lock')
    require(sha(lock) == LOCK_SHA, 'lockfile digest mismatch')
    require(sha(git(repo, 'show', REVISION + ':Gemfile.academy')) == GEMFILE_SHA, 'source Gemfile digest mismatch')
    require(git(repo, 'rev-parse', REVISION + '^{commit}').decode().strip() == REVISION, 'source revision mismatch')
    return lock

def stage(repo, artifact, output):
    lock = verify(repo, artifact)
    require(output.is_absolute() and output.resolve() == output and not output.exists(), 'new canonical absolute output path required')
    parent = output.parent.stat()
    require(parent.st_uid == os.geteuid() and not parent.st_mode & 0o022, 'output parent must be private to operator')
    # Never extract an arbitrary archive. git archive exports the exact reviewed
    # tracked tree, excluding local modifications and untracked credentials.
    with tempfile.TemporaryDirectory(prefix='.rinzler-stage-', dir=output.parent) as tmp:
        root = Path(tmp) / 'package'
        root.mkdir(mode=0o700)
        api = root / 'api'
        api.mkdir()
        archive = Path(tmp) / 'source.tar'
        with archive.open('wb') as stream:
            subprocess.run(['git', '-C', str(repo), 'archive', '--format=tar', REVISION], stdout=stream, check=True)
        subprocess.run(['tar', '--extract', '--file', str(archive), '--directory', str(api), '--no-same-owner', '--no-same-permissions'], check=True)
        (api / 'Gemfile.academy.lock').write_bytes(lock)
        shutil.copytree(api, root / 'worker', symlinks=True)
        shutil.copytree(api / 'deploy/academy/systemd', root / 'systemd', symlinks=True)
        (root / 'SOURCE_REVISION').write_text(REVISION + '\n')
        (root / 'DEPENDENCIES.sha256').write_text(f'{GEMFILE_SHA}  Gemfile.academy\n{LOCK_SHA}  Gemfile.academy.lock\n')
        # Reserve the destination atomically; do not overwrite an existing tree.
        output.mkdir(mode=0o700)
        for child in root.iterdir():
            child.rename(output / child.name)
    print('PASS: verified, pinned staging package created; no services changed')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', required=True, type=Path)
    parser.add_argument('--artifact', required=True, type=Path)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    require(os.geteuid() != 0, 'run as a non-root staging operator')
    if args.output is None:
        verify(args.repo, args.artifact)
        print('PASS: exact accepted source and dependency checksums verified')
    else:
        stage(args.repo, args.artifact, args.output)

if __name__ == '__main__':
    main()
