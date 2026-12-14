#!/usr/bin/env python3
"""Start an Xcode Cloud build from GitHub Actions through the App Store Connect API.

    xcode_cloud.py list
        Print this app's Xcode Cloud workflows and the branches and tags Xcode Cloud can see.
        Use it to check the setup before the first real start.
    xcode_cloud.py start --workflow NAME --ref REF [--clean] [--wait] [--timeout MINUTES]
        Start the Xcode Cloud workflow NAME on REF (a branch name, or refs/heads/... or refs/tags/...).
        With --wait, follow the build until Xcode Cloud finishes it and fail if it didn't succeed.

Xcode Cloud does the building, signing and the TestFlight upload. Which TestFlight group gets the build is
set in the Xcode Cloud workflow's TestFlight Internal Testing post-action, not here. The workflow needs a
Manual Start condition that covers REF, or App Store Connect refuses the start.

The key comes from the environment: ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH (the AuthKey .p8 file).
The app is found by its bundle ID (ASC_BUNDLE_ID). Standard library only, plus the system openssl to sign
the token, so it runs on any GitHub-hosted runner without installing anything.
"""
import argparse, base64, json, os, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

API = 'https://api.appstoreconnect.apple.com'


def b64url(b):
    return base64.urlsafe_b64encode(b).rstrip(b'=').decode()


def der_to_raw(der):
    """An ECDSA signature from openssl (DER SEQUENCE of two INTEGERs) as the 64-byte r||s that JWT ES256 wants."""
    def length(i):
        n = der[i]
        if n < 0x80: return n, i + 1
        k = n & 0x7f
        return int.from_bytes(der[i + 1:i + 1 + k], 'big'), i + 1 + k
    assert der[0] == 0x30, 'not a DER sequence'
    _, i = length(1)
    out = b''
    for _ in range(2):
        assert der[i] == 0x02, 'not a DER integer'
        n, i = length(i + 1)
        v = der[i:i + n].lstrip(b'\x00'); i += n
        out += v.rjust(32, b'\x00')
    return out


def token():
    kid, iss, path = os.environ.get('ASC_KEY_ID'), os.environ.get('ASC_ISSUER_ID'), os.environ.get('ASC_KEY_PATH')
    if not (kid and iss and path and os.path.exists(path) and os.path.getsize(path)):
        sys.exit('::error::ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH (the .p8 file) must be set. '
                 'Add the KEY_ID, ISSUER_ID and BAE64_P8 secrets to this repository.')
    now = int(time.time())
    head = b64url(json.dumps({'alg': 'ES256', 'kid': kid, 'typ': 'JWT'}).encode())
    body = b64url(json.dumps({'iss': iss, 'iat': now, 'exp': now + 1100, 'aud': 'appstoreconnect-v1'}).encode())
    msg = (head + '.' + body).encode()
    der = subprocess.run(['openssl', 'dgst', '-sha256', '-sign', path], input=msg, capture_output=True, check=True).stdout
    return head + '.' + body + '.' + b64url(der_to_raw(der))


def errors(j):
    return '; '.join('%s: %s' % (e.get('code', ''), e.get('detail', e.get('title', ''))) for e in j.get('errors', [])) or json.dumps(j)[:400]


def fail(what, code, j, hint=''):
    sys.exit('::error::%s failed (HTTP %s): %s%s' % (what, code, errors(j), ('. ' + hint) if hint else ''))


class ASC:
    def __init__(self):
        self.tok, self.made = None, 0

    def call(self, method, path, query=None, body=None):
        """(HTTP status, JSON body). Errors are returned too, so callers can explain the ones they expect."""
        if not self.tok or time.time() - self.made > 900:        # tokens live about 18 minutes; a wait can be longer
            self.tok, self.made = token(), time.time()
        url = (path if path.startswith('http') else API + path) + ('?' + urllib.parse.urlencode(query) if query else '')
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(url, data=data, method=method,
                                     headers={'Authorization': 'Bearer ' + self.tok, 'Content-Type': 'application/json'})
        for attempt in range(4):
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    raw = r.read()
                    return r.status, (json.loads(raw) if raw else {})
            except urllib.error.HTTPError as e:
                raw = e.read()
                try: payload = json.loads(raw)
                except ValueError: payload = {'raw': raw.decode(errors='replace')}
                if e.code in (429, 500, 502, 503, 504) and attempt < 3 and method == 'GET':
                    time.sleep(10 * (attempt + 1)); continue
                return e.code, payload
            except urllib.error.URLError:
                if attempt == 3: raise
                time.sleep(10 * (attempt + 1))

    def get(self, path, query=None, hint=''):
        code, j = self.call('GET', path, query)
        if code != 200: fail('GET ' + path.replace(API, ''), code, j, hint)
        return j

    def get_all(self, path, query=None, hint=''):
        """Every item of a paged list."""
        items = []
        while path:
            j = self.get(path, query, hint)
            items += j.get('data', [])
            path, query = j.get('links', {}).get('next'), None
        return items


def product(asc):
    bundle = os.environ.get('ASC_BUNDLE_ID')
    if not bundle: sys.exit('::error::ASC_BUNDLE_ID is not set')
    apps = [a for a in asc.get('/v1/apps', {'filter[bundleId]': bundle, 'fields[apps]': 'bundleId,name'})['data']
            if a['attributes']['bundleId'] == bundle]
    if not apps: sys.exit('::error::No app with bundle ID %s in App Store Connect (or the API key cannot see it)' % bundle)
    app = apps[0]
    code, j = asc.call('GET', '/v1/apps/%s/ciProduct' % app['id'])
    if code == 404 or not j.get('data'):
        sys.exit('::error::%s is not set up for Xcode Cloud yet. Set it up once in Xcode (Integrate > Create Workflow), '
                 'then run this again.' % app['attributes']['name'])
    if code != 200: fail('GET ciProduct', code, j, 'Xcode Cloud needs an API key with the Admin or App Manager role')
    return app['attributes']['name'], j['data']['id']


def workflows(asc, prod):
    return asc.get_all('/v1/ciProducts/%s/workflows' % prod, {'fields[ciWorkflows]': 'name,isEnabled,isLockedForEditing', 'limit': '200'})


def repository(asc, prod):
    repos = asc.get_all('/v1/ciProducts/%s/primaryRepositories' % prod,
                        {'fields[scmRepositories]': 'ownerName,repositoryName,httpCloneUrl,sshCloneUrl', 'limit': '50'})
    if not repos: sys.exit('::error::Xcode Cloud has no repository for this app yet')
    want = os.environ.get('GITHUB_REPOSITORY', '').lower()
    for r in repos:
        a = r['attributes']
        if want and ('%s/%s' % (a.get('ownerName', ''), a.get('repositoryName', ''))).lower() == want:
            return r
    if len(repos) == 1: return repos[0]
    sys.exit('::error::Xcode Cloud lists %d repositories for this app and none is %s' % (len(repos), want or 'GITHUB_REPOSITORY'))


def git_refs(asc, repo):
    refs = asc.get_all('/v1/scmRepositories/%s/gitReferences' % repo['id'],
                       {'fields[scmGitReferences]': 'name,canonicalName,isDeleted,kind', 'limit': '200'})
    return [r for r in refs if not r['attributes'].get('isDeleted')]


def canonical(ref):
    ref = ref.strip()
    return ref if ref.startswith('refs/') else 'refs/heads/' + ref


def find_ref(asc, repo, ref, patience):
    """Xcode Cloud learns about a new branch or tag a little after GitHub does, so look again for a while."""
    want = canonical(ref)
    deadline = time.time() + patience
    while True:
        for r in git_refs(asc, repo):
            if r['attributes'].get('canonicalName') == want:
                return r
        if time.time() >= deadline:
            sys.exit('::error::Xcode Cloud does not see %s in %s yet. Check the name, and that the Xcode Cloud GitHub app '
                     'can read this repository.' % (want, repo['attributes'].get('repositoryName', 'the repository')))
        print('Xcode Cloud does not see %s yet; looking again in 20 seconds.' % want, flush=True)
        time.sleep(20)


def summary(lines):
    path = os.environ.get('GITHUB_STEP_SUMMARY')
    if path:
        with open(path, 'a') as f: f.write('\n'.join(lines) + '\n')


def cmd_list(asc, args):
    name, prod = product(asc)
    print('App: %s (Xcode Cloud product %s)' % (name, prod))
    print('\nXcode Cloud workflows:')
    for w in workflows(asc, prod):
        a = w['attributes']
        print('  %-40s %s  id %s' % (a['name'], 'enabled' if a.get('isEnabled') else 'DISABLED', w['id']))
    repo = repository(asc, prod)
    a = repo['attributes']
    print('\nRepository: %s/%s' % (a.get('ownerName'), a.get('repositoryName')))
    for r in sorted(git_refs(asc, repo), key=lambda r: r['attributes'].get('canonicalName', '')):
        print('  ' + r['attributes'].get('canonicalName', r['attributes'].get('name')))


def cmd_start(asc, args):
    name, prod = product(asc)
    flows = workflows(asc, prod)
    match = [w for w in flows if w['attributes']['name'] == args.workflow or w['id'] == args.workflow]
    if not match:
        names = ', '.join('"%s"' % w['attributes']['name'] for w in flows) or 'none'
        sys.exit('::error::No Xcode Cloud workflow named "%s" for %s. Its workflows: %s' % (args.workflow, name, names))
    flow = match[0]
    if not flow['attributes'].get('isEnabled'):
        sys.exit('::error::The Xcode Cloud workflow "%s" is turned off. Turn it on in App Store Connect > Xcode Cloud.' % args.workflow)
    repo = repository(asc, prod)
    ref = find_ref(asc, repo, args.ref, args.patience)

    body = {'data': {'type': 'ciBuildRuns', 'attributes': {},
                     'relationships': {'workflow': {'data': {'type': 'ciWorkflows', 'id': flow['id']}},
                                       'sourceBranchOrTag': {'data': {'type': 'scmGitReferences', 'id': ref['id']}}}}}
    if args.clean: body['data']['attributes']['clean'] = True
    code, j = asc.call('POST', '/v1/ciBuildRuns', body=body)
    if code not in (200, 201):
        fail('Starting Xcode Cloud workflow "%s" on %s' % (args.workflow, ref['attributes']['canonicalName']), code, j,
             'Check that the workflow has a Manual Start condition that covers this branch or tag, and that the API key '
             'has the Admin or App Manager role')
    run = j['data']
    number = run['attributes'].get('number')
    commit = (run['attributes'].get('sourceCommit') or {}).get('commitSha', '')[:7]
    print('Started Xcode Cloud build %s of "%s" for %s on %s %s' % (number, args.workflow, name, ref['attributes']['name'], commit))
    summary(['### Xcode Cloud', '',
             'Started build **%s** of workflow **%s** for %s on `%s` %s.' % (number, args.workflow, name, ref['attributes']['name'], commit),
             '', 'Follow it in App Store Connect > %s > Xcode Cloud > Builds, or in Xcode > Report navigator > Cloud.' % name])
    if args.wait:
        wait(asc, run['id'], number, args.timeout)


def wait(asc, run_id, number, timeout):
    deadline, last = time.time() + timeout * 60, None
    while True:
        a = asc.get('/v1/ciBuildRuns/%s' % run_id, {'fields[ciBuildRuns]': 'number,executionProgress,completionStatus,cancelReason'})['data']['attributes']
        state = a.get('executionProgress')
        if state != last:
            print('Build %s: %s' % (number, state), flush=True); last = state
        if state == 'COMPLETE':
            status = a.get('completionStatus')
            versions = [b['attributes'].get('version') for b in
                        asc.get('/v1/ciBuildRuns/%s/builds' % run_id, {'fields[builds]': 'version'}).get('data', [])]
            done = 'Build %s finished: %s' % (number, status)
            if versions: done += '. App Store Connect build number %s' % ', '.join(sorted(set(v for v in versions if v)))
            print(done)
            summary(['', done + '.'])
            if status != 'SUCCEEDED':
                sys.exit('::error::Xcode Cloud build %s ended %s. Its logs are in App Store Connect > Xcode Cloud.' % (number, status))
            return
        if time.time() >= deadline:
            print('::warning::Stopped following build %s after %d minutes. It is still running in Xcode Cloud.' % (number, timeout))
            return
        time.sleep(60)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest='cmd', required=True)
    sub.add_parser('list')
    s = sub.add_parser('start')
    s.add_argument('--workflow', required=True, help='Xcode Cloud workflow name (or its id)')
    s.add_argument('--ref', required=True, help='branch name, or refs/heads/... or refs/tags/...')
    s.add_argument('--clean', action='store_true', help='start without Xcode Cloud\'s derived-data cache')
    s.add_argument('--wait', action='store_true', help='follow the build until it finishes')
    s.add_argument('--timeout', type=int, default=90, help='minutes to follow the build (default 90)')
    s.add_argument('--patience', type=int, default=180, help='seconds to wait for Xcode Cloud to see a new ref (default 180)')
    args = p.parse_args()
    {'list': cmd_list, 'start': cmd_start}[args.cmd](ASC(), args)


if __name__ == '__main__':
    main()
