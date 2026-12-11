#!/usr/bin/env python3
"""[omni] App Store Connect API helper for .github/workflows/testflight.yml. Never prints secrets.

  asc.py prepare                       register the extension bundle IDs and enable the app's capabilities
  asc.py testers                       make sure the internal group "Omni Internal" exists, sees every build, and has
                                       the team's Account Holder / Admin users in it
  asc.py wait VERSION BUILD [MINUTES]  wait for that build to finish processing; print its TestFlight state

Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (the .p8), ASC_APP_ID (numeric App Store Connect app ID), BUNDLE_ID.
Needs: pip install pyjwt cryptography
"""
import json, os, sys, time, urllib.error, urllib.request

import jwt

API = 'https://api.appstoreconnect.apple.com/v1'
BUNDLE = os.environ.get('BUNDLE_ID', 'co.omniaiagency.hq')
APP_ID = os.environ.get('ASC_APP_ID', '')
GROUP = 'Omni Internal'


def token():
    key = open(os.environ['ASC_KEY_PATH']).read()
    now = int(time.time())
    return jwt.encode({'iss': os.environ['ASC_ISSUER_ID'], 'iat': now, 'exp': now + 1000, 'aud': 'appstoreconnect-v1'},
                      key, algorithm='ES256', headers={'kid': os.environ['ASC_KEY_ID'], 'typ': 'JWT'})


def call(method, path, body=None, ok=(200, 201, 204)):
    url = path if path.startswith('http') else API + path
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={'Authorization': 'Bearer ' + token(), 'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            data = json.loads(raw)
        except ValueError:
            data = {'raw': raw[:500].decode(errors='replace')}
        if e.code not in ok:
            errs = '; '.join(f"{x.get('code')}: {x.get('detail')}" for x in data.get('errors', [])) or str(data)[:300]
            print(f'  {method} {path.split("?")[0]} -> HTTP {e.code} {errs}')
        return e.code, data


def bundle_id(identifier):
    _, data = call('GET', f'/bundleIds?filter[identifier]={identifier}&limit=20')
    for item in data.get('data', []):
        if item['attributes']['identifier'] == identifier:
            return item['id']
    return None


def ensure_bundle(identifier, name):
    found = bundle_id(identifier)
    if found:
        print(f'bundle ID {identifier}: exists')
        return found
    status, data = call('POST', '/bundleIds', {'data': {'type': 'bundleIds', 'attributes': {
        'identifier': identifier, 'name': name, 'platform': 'IOS'}}})
    print(f'bundle ID {identifier}: {"registered" if status == 201 else f"HTTP {status}"}')
    return data.get('data', {}).get('id')


def ensure_capability(bid, identifier, capability):
    _, data = call('GET', f'/bundleIds/{bid}/bundleIdCapabilities')
    have = {c['attributes']['capabilityType'] for c in data.get('data', [])}
    if capability in have:
        print(f'  {identifier}: {capability} already on')
        return
    status, _ = call('POST', '/bundleIdCapabilities', {'data': {'type': 'bundleIdCapabilities',
                     'attributes': {'capabilityType': capability},
                     'relationships': {'bundleId': {'data': {'type': 'bundleIds', 'id': bid}}}}}, ok=(201, 409))
    print(f'  {identifier}: {capability} {"enabled" if status == 201 else f"HTTP {status}"}')


def prepare():
    main = ensure_bundle(BUNDLE, 'Omni')
    ext = {f'{BUNDLE}.notifications': ('Omni Notifications', []),
           f'{BUNDLE}.share': ('Omni Share', ['APP_GROUPS']),
           f'{BUNDLE}.talk': ('Omni Live Activity', [])}
    if main:
        for cap in ['PUSH_NOTIFICATIONS', 'APP_GROUPS', 'HEALTHKIT', 'ASSOCIATED_DOMAINS', 'USERNOTIFICATIONS_COMMUNICATION']:
            ensure_capability(main, BUNDLE, cap)
    for identifier, (name, caps) in ext.items():
        bid = ensure_bundle(identifier, name)
        for cap in caps:
            if bid:
                ensure_capability(bid, identifier, cap)


def testers():
    _, groups = call('GET', f'/apps/{APP_ID}/betaGroups?limit=50')
    group = next((g for g in groups.get('data', []) if g['attributes']['name'] == GROUP), None)
    if not group:
        status, data = call('POST', '/betaGroups', {'data': {'type': 'betaGroups', 'attributes': {
            'name': GROUP, 'isInternalGroup': True, 'hasAccessToAllBuilds': True},
            'relationships': {'app': {'data': {'type': 'apps', 'id': APP_ID}}}}})
        group = data.get('data')
        print(f'beta group {GROUP}: {"created" if status == 201 else f"HTTP {status}"}')
    else:
        print(f'beta group {GROUP}: exists')
    if not group:
        return
    _, users = call('GET', '/users?limit=100')
    _, members = call('GET', f'/betaGroups/{group["id"]}/betaTesters?limit=200')
    have = {m['attributes'].get('email', '').lower() for m in members.get('data', [])}
    for u in users.get('data', []):
        a = u['attributes']
        roles = set(a.get('roles') or [])
        if not roles & {'ACCOUNT_HOLDER', 'ADMIN', 'APP_MANAGER', 'DEVELOPER'}:
            continue
        email = a.get('username') or a.get('email') or ''
        who = f"{a.get('firstName', '')} {a.get('lastName', '')}".strip() or 'a team member'
        if email.lower() in have:
            print(f'tester {who}: already in {GROUP}')
            continue
        status, _ = call('POST', '/betaTesters', {'data': {'type': 'betaTesters', 'attributes': {
            'email': email, 'firstName': a.get('firstName', ''), 'lastName': a.get('lastName', '')},
            'relationships': {'betaGroups': {'data': [{'type': 'betaGroups', 'id': group['id']}]}}}}, ok=(201, 409))
        print(f'tester {who} ({",".join(sorted(roles))}): {"added" if status == 201 else f"HTTP {status}"}')


def wait(version, build, minutes=45):
    deadline = time.time() + float(minutes) * 60
    while True:
        _, data = call('GET', f'/builds?filter[app]={APP_ID}&filter[version]={build}'
                              f'&filter[preReleaseVersion.version]={version}&include=buildBetaDetail&limit=5')
        builds = data.get('data', [])
        if builds:
            b = builds[0]
            state = b['attributes'].get('processingState')
            detail = next((x for x in data.get('included', []) if x['type'] == 'buildBetaDetails'), None)
            internal = detail and detail['attributes'].get('internalBuildState')
            print(f'build {version} ({build}): processing {state}, internal testing {internal}', flush=True)
            if state in ('VALID', 'FAILED', 'INVALID'):
                if state == 'VALID' and b['attributes'].get('usesNonExemptEncryption') is None:
                    call('PATCH', f'/builds/{b["id"]}', {'data': {'type': 'builds', 'id': b['id'],
                         'attributes': {'usesNonExemptEncryption': False}}})
                    print('export compliance: set to no non-exempt encryption')
                return 0 if state == 'VALID' else 1
        else:
            print(f'build {version} ({build}): not in App Store Connect yet', flush=True)
        if time.time() > deadline:
            print('stopped waiting; the build is still processing (check App Store Connect › TestFlight)')
            return 0
        time.sleep(60)


if __name__ == '__main__':
    cmd = sys.argv[1] if len(sys.argv) > 1 else ''
    if cmd == 'prepare':
        prepare()
    elif cmd == 'testers':
        testers()
    elif cmd == 'wait':
        sys.exit(wait(*sys.argv[2:5]))
    else:
        print(__doc__)
        sys.exit(2)
