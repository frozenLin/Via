#!/usr/bin/env python3
"""Run the Via store in fresh processes against a synthetic Arc installation on macOS."""
import json
import os
import subprocess
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SPACES = 12
REFERENCE = datetime(2001, 1, 1, tzinfo=timezone.utc)


def probe(*args):
    subprocess.run(['/bin/bash', '-euo', 'pipefail', '-c',
                    'source scripts/via-import-harness.sh; "$@"', 'stress', *args],
                   cwd=REPO, check=True)


def profile(index):
    if not index:
        return {'default': True}
    return {'custom': {'_0': {'directoryBasename': f'Profile {index}', 'machineID': 'fixture'}}}


def fixture(extended):
    """Same titles and URLs are intentional. IDs distinguish items, including two panes."""
    items, spaces, favorites, archive = {}, {}, [], []

    def row(key, data, children=(), title=None):
        items[key] = dict(id=key, childrenIds=list(children), data=data, createdAt=800000000, title=title)
        for child in children:
            items[child]['parentID'] = key
        return key

    def page(key, path=None):
        return {'tab': {'savedURL': 'https://example.test/' + (path or key), 'savedTitle': key}}

    def tab(key, path=None):
        title = 'Twin' if path == 'duplicate' else key
        return row(key, page(title, path), title=title)

    for i in range(3):  # The fourth profile must never inherit another profile's favorites.
        key = f'fav{i}'
        container = {'itemContainer': {'containerType': {'topApps': {'_0': profile(i)}}}}
        favorites.extend([profile(i), row(key, container, [tab(key + '-tab')])])

    for i in range(SPACES):
        sid = f's{i}'
        pinned = [tab(f'{sid}-p{j}', 'duplicate' if j in (0, 199) else None) for j in range(200)]
        if extended:
            pinned.append(tab(sid + '-extra', 'duplicate'))
        for depth in range(10):
            pinned = [row(f'{sid}-f{depth}', {'list': {}}, pinned, 'Research')]
        pinned.append(row(sid + '-other', {'list': {}}, [tab(sid + '-note')], 'Research'))
        today = [tab(f'{sid}-t{j}') for j in range(50)]
        left, right = [tab(sid + pane, 'duplicate') for pane in ('-left', '-right')]
        layout = dict(layoutOrientation='vertical' if i % 2 else 'horizontal',
                      itemWidthFactors=[left, .38, right, .62], focusItemID=right)
        today.append(row(sid + '-split', {'splitView': layout}, [left, right], 'Compare'))
        container = {'itemContainer': {'containerType': {'spaceItems': {'_0': sid}}}}
        roots = ['pinned', row(sid + '-pin', container, pinned),
                 'unpinned', row(sid + '-today', container, today)]
        spaces[sid] = dict(id=sid, title='项目', profile=profile(i % 4), containerIDs=roots)

    for i in range(4800 + (SPACES if extended else 0)):
        key = f'old{i}'
        item = dict(id=key, childrenIds=[], title=key, data=page(key, f'old/{i % 24}'))
        archive.append(dict(sidebarItem=item, archivedAt=800000000 - i, reason='auto',
                            source={'space': {'_0': f's{i % SPACES}'}}))

    def pairs(mapping):
        return [part for pair in mapping.items() for part in pair]

    main = dict(spaces=pairs(spaces), items=pairs(items), topAppsContainerIDs=favorites)
    sidebar = {'sidebar': {'containers': [{'spaces': [], 'items': []}, main]}, 'version': 1}
    names = {f'Profile {p}': {'name': 'Same'} for p in range(1, 4)}
    # Duplicate IDs at both ends catch both first-wins and last-wins behavior.
    stale = [dict(entry, archivedAt=790000000, reason='manual') for entry in archive[:2]]
    raw = [stale[0], *archive, stale[1]]
    files = {'StorableSidebar.json': sidebar, 'StorableArchiveItems.json': {'items': raw},
             'User Data/Local State': {'profile': {'info_cache': names}}}
    return files, spaces, items, archive


def verify(data, spaces, source, archive, edited):
    def read(name):
        return json.loads((data / (name + '.json')).read_bytes())

    origins, document, saved = read('arc-origins'), read('sidebar'), read('archive')
    assert set(origins['spaces']) == set(spaces)
    assert document['spaceOrder'] == [origins['spaces'][sid] for sid in spaces]
    assert len(set(document['spaceOrder'])) == len(document['spaces']) == len(spaces)
    assert set(origins['profiles']) == {f'Profile {p}' for p in range(1, 4)}
    assert set(origins['profiles'].values()) == {p['id'] for p in document['profiles']}
    assert len(set(origins['profiles'].values())) == len(document['profiles']) == 3
    assert {p['name'] for p in document['profiles']} == {'Private' if edited else 'Same'}
    target = {s['id']: s for s in document['spaces']}
    rows = {it['id']: it for it in document['items']}
    identities = {**origins['spaces'], **origins['profiles']}

    def check_tab(expected, actual):
        src = expected['data']['tab']
        tab = actual['data']['tab']['_0']
        assert tab['url'] == tab['savedURL'] == src['savedURL'], expected['id']
        assert tab['savedTitle'] == src['savedTitle'], expected['id']

    def check_tree(parent, keys):
        ids = rows[parent]['children']
        assert len(ids) == len(keys), (keys[:1], len(keys), len(ids))
        for key, uid in zip(keys, ids):
            expected, row = source[key], rows[uid]
            assert identities.setdefault(key, uid) == uid, key
            assert row['parentID'] == parent, key
            title = 'Local' if edited and key.endswith('-p0') else expected['title']
            assert row['title'] == title, key
            if 'tab' in expected['data']:
                check_tab(expected, row)
            elif 'list' in expected['data']:
                assert 'folder' in row['data'], key
            else:
                layout = expected['data']['splitView']
                split = row['data']['split']['_0']
                assert split['orientation'] == layout['layoutOrientation'], key
                assert split['focusTabID'] == row['children'][1], key
                factors = split['widthFactors']
                assert dict(zip(factors[::2], factors[1::2])) == dict(zip(row['children'], [.38, .62])), key
            check_tree(uid, expected['childrenIds'])

    for i, (sid, space) in enumerate(spaces.items()):
        local = target[origins['spaces'][sid]]
        p = i % 4
        assert local['title'] == (f'Local {i}' if edited else space['title'] + (f' {i+1}' if i else ''))
        assert local.get('profileID') == origins['profiles'].get(f'Profile {p}'), sid
        roots = [f'fav{p}', *space['containerIDs'][1::2]]
        for root, kind in zip(roots, ('favorites', 'pinned', 'today')):
            uid = local[kind + 'ContainerID']
            assert identities.setdefault(root, uid) == uid, root
            check_tree(uid, source.get(root, {}).get('childrenIds', []))
    assert len(rows) == len(document['items']) == len(source) + 1  # An empty fourth favorite list.
    assert len(saved) == len(archive), (len(saved), len(archive))
    for before, after in zip(archive, saved):
        item, local = before['sidebarItem'], after['item']
        identities[item['id']] = local['id']
        assert after['sourceSpaceID'] == origins['spaces'][before['source']['space']['_0']]
        expected_date = REFERENCE + timedelta(seconds=before['archivedAt'])
        assert after['archivedAt'] == expected_date.strftime('%Y-%m-%dT%H:%M:%SZ')
        assert after['reason'] == before['reason'] and local['title'] == item['title']
        check_tab(item, local)
    assert len(set(identities.values())) == len(identities)
    return identities


def simulate_p5(data, identities):
    # P5 recorded only spaces and profiles, and collapsed siblings with identical URLs.
    path = data / 'arc-origins.json'
    prior = json.loads(path.read_bytes())
    path.write_text(json.dumps({k: prior[k] for k in ('spaces', 'profiles')}))
    path = data / 'sidebar.json'
    doc = json.loads(path.read_bytes())
    omitted = {identities.pop('s0-p199'), identities.pop('s0-extra')}
    doc['items'] = [row for row in doc['items'] if row['id'] not in omitted]
    for row in doc['items']:
        row['children'] = [uid for uid in row['children'] if uid not in omitted]
    path.write_text(json.dumps(doc))


def exercise(work):
    arc, data = work / 'Arc', work / 'data'
    arc.mkdir()
    data.mkdir()
    (arc / 'User Data').mkdir()
    identities = {}
    for phase in ('seed', 'edit', 'repeat', 'extend', 'legacy', 'repeat', 'cycle', 'inspect'):
        if phase in ('seed', 'extend'):
            files, spaces, items, archive = fixture(phase == 'extend')
            copies = {arc / key: json.dumps(value).encode() for key, value in files.items()}
            for path, contents in copies.items():
                path.write_bytes(contents)
        if phase == 'legacy':
            simulate_p5(data, identities)
            print('Repair two collapsed P5 siblings', flush=True)
        if phase == 'cycle':
            path = arc / 'StorableSidebar.json'
            items['s0-f0']['childrenIds'].append('s0-f9')
            copies[path] = json.dumps(files[path.name]).encode()
            path.write_bytes(copies[path])
            items['s0-f0']['childrenIds'].pop()
        probe('via_import_run', work, arc, data, 'extend' if phase == 'legacy' else phase)
        assert all(path.read_bytes() == contents for path, contents in copies.items())
        current = verify(data, spaces, items, archive, phase != 'seed')
        assert identities.items() <= current.items(), phase
        identities = current
    print('PASS: synthetic Arc import, local edits, repeat, incremental import and restart')


if __name__ == '__main__':
    if not __debug__:
        raise SystemExit('Run without -O to enable verification.')
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='via-arc-stress-') as tmp:
        root = Path(tmp).resolve()
        probe('via_import_build', root, REPO / 'Tests/ViaArcStress.swift')
        exercise(root)
