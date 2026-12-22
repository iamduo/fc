"""Verify the stock register and preserve a private, runnable renderer snapshot."""
import argparse
from hashlib import sha256
from importlib.metadata import version
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from filmcomputer import fast, material, stocks
from filmcomputer.types import STOCKS
from filmcomputer.versions import history

ROOT=Path(__file__).resolve().parents[1]
ARCHIVE=ROOT/'.stock-archive'


def default_renderer(stock):
    if stocks.is_custom(stock):
        return stocks.fingerprint(stock), stocks.fingerprint(stock, accelerated=True)
    # Snapshot verification also runs against earlier packages on sys.path.
    if Path(material.__file__).with_name('slides.py').exists():
        from filmcomputer import slides
        if slides.is_upgraded(stock):
            return slides.fingerprint(stock), slides.fingerprint(stock, accelerated=True)
    if stock != 'neutral' and Path(material.__file__).with_name('grain_sampling.py').exists():
        from filmcomputer import grain_sampling
        return grain_sampling.fingerprint(stock), grain_sampling.fingerprint(stock, accelerated=True)
    return material.fingerprint(stock), fast.fingerprint(stock)


def active_entry(stock, entries):
    # A rollback can put an earlier revision back in service without deleting
    # later evidence. The installed renderer determines which entry is active.
    renderer,_=default_renderer(stock)
    for record in entries:
        if record['reference_sha256']==renderer:
            return record
    raise ValueError(f'{stock} renderer differs from every registered revision')


def check():
    """Validate the installed profiles and both implementations against the register."""
    if set(history())!=STOCKS:
        raise ValueError('Register every material, including Neutral and Original')
    revisions=set()
    profiles={}
    for stock,entries in history().items():
        hashes=set()
        for record in entries:
            label=record['revision']
            if not all(record[k].strip() for k in ('revision','name','date','change','evidence')):
                raise ValueError(f'Incomplete change record for {stock}')
            if label in revisions or record['reference_sha256'] in hashes:
                raise ValueError(f'Ambiguous stock revision {label}')
            revisions.add(label)
            hashes.add(record['reference_sha256'])
        active=active_entry(stock,entries)
        paths={n:material._path(n) for n in stocks.profile_names(stock)}
        if active['profiles']!={n:sha256(p.read_bytes()).hexdigest() for n,p in paths.items()}:
            raise ValueError(f'{stock} uses different profile data from {active["revision"]}')
        if active['accelerated_sha256']!=default_renderer(stock)[1]:
            raise ValueError(f'{stock} renderer differs from {active["revision"]}')
        if not stocks.is_custom(stock):
            original = next((r for r in entries if r['reference_sha256'] == material.fingerprint(stock)), None)
            if not original or original['profiles'] != active['profiles'] or original['accelerated_sha256'] != fast.fingerprint(stock):
                raise ValueError(f'{stock} renderer differs from {active["revision"]}')
            # Older archived packages predate the optional renderer.
            if stock != 'neutral' and Path(material.__file__).with_name('grain_v2.py').exists():
                from filmcomputer import grain_v2
                reference = grain_v2.fingerprint(stock)
                experiment = next((r for r in entries if r['reference_sha256'] == reference), None)
                if (not experiment or experiment['profiles'] != active['profiles']
                        or experiment['accelerated_sha256'] != grain_v2.fingerprint(stock, accelerated=True)):
                    raise ValueError(f'{stock} stock grain differs from its registered experiment')
            if stock != 'neutral' and Path(material.__file__).with_name('grain_sampling.py').exists():
                from filmcomputer import grain_sampling
                v2_ref = grain_sampling.fingerprint(stock)
                v2_entry = next((r for r in entries if r['reference_sha256'] == v2_ref), None)
                if (not v2_entry or v2_entry['profiles'] != active['profiles']
                        or v2_entry['accelerated_sha256'] != grain_sampling.fingerprint(stock, accelerated=True)):
                    raise ValueError(f'{stock} revision 2 sampling differs from its registered entry')
        profiles.update(paths)
    return profiles


def git(*args):
    return subprocess.check_output(['git',*args],cwd=ROOT).decode().strip()


def snapshot():
    """Archive only committed renderer code and verified external profile files."""
    profiles=check()
    commit=git('rev-parse','HEAD')
    if git('status','--porcelain','--','filmcomputer'):
        raise ValueError('Commit the renderer and stock register before making a snapshot')
    dest=ARCHIVE/commit
    if dest.exists():
        raise FileExistsError(f'Existing snapshot left unchanged at {dest}')
    ARCHIVE.mkdir(mode=0o700,exist_ok=True)
    # Use the same path spelling as material._path, including the sibling
    # directory (../pocketlab) in the default development environment.
    data=Path(os.environ['FC_DATA'])
    with tempfile.TemporaryDirectory(dir=ARCHIVE) as tmp:
        folder=Path(tmp)
        for path in git('ls-files','--','filmcomputer').splitlines():
            local=folder/path
            local.parent.mkdir(parents=True,exist_ok=True)
            local.write_bytes(subprocess.check_output(['git','show',f'{commit}:{path}'],cwd=ROOT))
        for name,path in profiles.items():
            local=folder/'stock-data'/path.relative_to(data)
            local.parent.mkdir(parents=True,exist_ok=True)
            shutil.copyfile(path,local)
        # Import the archived copy in a clean interpreter to catch missing
        # files, stale paths and profile changes during the copy.
        verify_script=('from research.stock_versions import check, material; '
                       'from pathlib import Path; '
                       'assert Path(material.__file__).resolve().parent == Path.cwd()/"filmcomputer"; check()')
        subprocess.run([sys.executable,'-c',verify_script],cwd=folder,check=True,
                       env=dict(os.environ,FC_DATA=str(folder/'stock-data'),PYTHONPATH=str(ROOT)))
        info=dict(commit=commit,python=sys.version,
                  packages={n:version(n) for n in ('colour-science','numpy','scipy','rawpy','Pillow',
                                                   'OpenImageIO','tifffile')},
                  revisions=[active_entry(k,v)['revision'] for k,v in history().items()],
                  files={str(p.relative_to(folder)):sha256(p.read_bytes()).hexdigest()
                         for p in sorted(folder.rglob('*')) if p.is_file()})
        (folder/'snapshot.json').write_text(json.dumps(info,indent=2)+'\n')
        folder.rename(dest)
    return dest


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['check','snapshot'])
    args=parser.parse_args()
    if args.action=='snapshot':
        print('Private snapshot saved in',snapshot())
    else:
        check()
        for stock,records in history().items():
            item=active_entry(stock,records)
            print(item['revision'],item['reference_sha256'][:12],item['accelerated_sha256'][:12])


if __name__=='__main__':
    main()
