#!/usr/bin/env python3
"""python3 release-local.py VERSION [stage] [--commit SHA]"""
import argparse
import fcntl
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
import signal
import time
import xml.etree.ElementTree as ET
from pathlib import Path

os.umask(0o077)
for var in ('GH_DEBUG','GITHUB_ENV','SPARKLE_PRIVATE_KEY','GH_REPO'):
    os.environ.pop(var, None)
os.environ.update(GH_HOST='github.com', GH_PAGER='cat', GH_PROMPT_DISABLED='1')
root = Path(__file__).resolve().parent
os.chdir(root)
repo = 'iamdevlinph/menubar-extension'
base = f'https://github.com/{repo}/releases'
account = 'ph.devlin.MenubarExtension'
team = 'C3R99JCSG9'
profile = 'MenubarExtension-release'
name = 'Menubar Extension.app'
stages = 'preflight build sign notarize sparkle verify draft publish public'.split()
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('version')
parser.add_argument('stage', choices=stages+['full'], nargs='?', default='verify')
parser.add_argument('--commit')
args = parser.parse_args()
v = args.version
tag = 'v'+v
stage = 'public' if args.stage == 'full' else args.stage
sha = args.commit
if v == '1.0.2':
    pinned = '412481e627819f811d0246595bf0da2bbbbc0f7c'
    if sha and sha != pinned:
        parser.error('Wrong reviewed commit')
    sha = pinned
if not re.fullmatch(r'\d+\.\d+\.\d+',v) or not re.fullmatch('[a-f0-9]{40}',sha or ''):
    parser.error('Provide X.Y.Z and --commit REVIEWED_SHA')
out = root/'dist'/'local'/tag
state = out/'state'
state.mkdir(parents=True,exist_ok=True)
lock = (state/'lock').open('a')
fcntl.flock(lock, fcntl.LOCK_EX|fcntl.LOCK_NB)
archive = f'MenubarExtension-{v}.zip'
image = f'MenubarExtension-{v}.dmg'
assets = [image,archive,'appcast.xml']

def check(ok, message):
    if not ok:
        raise SystemExit(message)

def run(*cmd, **kwargs):
    return subprocess.run(cmd,check=True,**kwargs)

def read(*cmd):
    return subprocess.check_output(cmd,text=True).strip()

def api(path, *args):
    return read('gh','api',f'repos/{repo}/{path}',*args)

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def remote():
    check(read('gh','api','repos/'+repo,'--jq','.visibility')=='public','Repository visibility changed')
    active = api('actions/workflows/release.yml/runs?per_page=100','--paginate','--jq',
                 '.workflow_runs[] | select(.status != "completed") | .id')
    check(not active,'Active release workflow '+active)
    releases = json.loads(api('releases?per_page=100','--paginate','--slurp'))
    matches = [r for page in releases for r in page if r['tag_name']==tag]
    check(len(matches)<=1,'Ambiguous releases')
    release = matches[0] if matches else None
    ref = read('git','ls-remote','--tags','origin','refs/tags/'+tag)
    if release and not release['draft']:
        check(ref and api('commits/'+tag,'--jq','.sha')==sha,'Published tag mismatch')
    else:
        check(not ref and not read('git','tag','-l',tag),'Tag already exists')
        if release:
            check((state/'draft').exists() and str(release['id'])==(state/'draft').read_text()
                  and release['target_commitish']==sha,'Unrecognized draft. Inspect it before continuing.')
        check(api('commits/main','--jq','.sha')==sha,'Remote main changed')
    return release

def app_info(app):
    info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
    check(info['CFBundleIdentifier']==account and info['SUPublicEDKey']==key and
          info['SUFeedURL']==base+'/latest/download/appcast.xml','Wrong app or Sparkle configuration')
    return info

def preflight(tmp):
    global key, identity, tools, src
    for tool in 'swift git gh python3 codesign security xcrun hdiutil ditto spctl'.split():
        check(shutil.which(tool),'Missing '+tool)
    run('xcodebuild','-version')
    run('xcode-select','-p')
    for tool in ['notarytool','stapler','lipo']:
        run('xcrun','--find',tool)
    check(read('git','remote','get-url','origin').removesuffix('.git') in
          ['git@github.com:'+repo,'https://github.com/'+repo],'Wrong origin')
    check(read('gh','api','user','--jq','.login')=='iamdevlinph','Wrong account')
    check(read('gh','api','repos/'+repo,'--jq','.visibility == "public" and .permissions.push')=='true',
          'Missing release access')
    run('git','fetch','origin','--tags')
    release = remote()
    if not release or release['draft']:
        check(read('git','rev-parse','origin/main')==sha,'Wrong origin/main')
    pin = state/'commit'
    if pin.exists():
        check(pin.read_text()==sha,'Checkpoint belongs to another commit')
    elif (state/'build.sha256').exists():
        check((state/'build.sha256').read_text().split()[0]==sha,'Wrong cached source')
    check(read('git','show',sha+':VERSION')==v,'Wrong VERSION')
    notes = read('git','show',sha+':RELEASE_NOTES.md')
    check('Menubar Extension '+v+'**' in notes,'Wrong notes')
    if v == "1.0.2" and (not release or release["draft"]):
        check(api('actions/workflows/verify.yml/runs?branch=main&event=push&head_sha='+sha,
                  '--jq','.workflow_runs[0].conclusion')=='success','Verification missing')
    pin.write_text(sha)
    src = tmp/'source'
    src.mkdir()
    with (tmp/'source.tar').open('wb') as f:
        run('git','archive',sha,stdout=f)
    run('tar','xf',tmp/'source.tar','-C',src)
    key = read('gh','variable','get','SPARKLE_PUBLIC_KEY','--repo',repo,'--env','macos-release')
    check(re.fullmatch('[A-Za-z0-9+/]{43}=',key),'Invalid public key')
    os.environ['SPARKLE_PUBLIC_KEY']=key
    old = Path('/Applications')/name
    if not old.exists() or plistlib.loads((old/'Contents/Info.plist').read_bytes())['CFBundleShortVersionString']!='1.0.1':
        run('gh','release','download','v1.0.1','--repo',repo,'-p','MenubarExtension-1.0.1.zip','-D',tmp)
        run('ditto','-x','-k',tmp/'MenubarExtension-1.0.1.zip',tmp/'old')
        old = tmp/'old'/name
    run('codesign','--verify','--strict','--deep','--all-architectures',old)
    run('spctl','-a','-t','execute',old)
    check('TeamIdentifier='+team in details(old),'Team mismatch')
    check(app_info(old)['CFBundleShortVersionString']=='1.0.1','Wrong baseline')
    ids = read('security','find-identity','-v','-p','codesigning')
    identity = ' '.join(line.split()[1] for line in ids.splitlines() if '"Developer ID Application:' in line and line.endswith('('+team+')"'))
    check(re.fullmatch('[A-F0-9]{40}',identity),'Expected one valid Developer ID Application identity')
    run('swift','package','resolve',cwd=src)
    tools, = (src/'.build/artifacts').rglob('bin/generate_keys')
    tools = tools.parent
    check(read(tools/'generate_keys','--account',account,'-p')==key,'Restore original Sparkle Keychain key')
    print('Verified reviewed source, Developer ID team and all three Sparkle keys.',flush=True)
    if stage not in ("build","sign"):
        run('xcrun','notarytool','history','--keychain-profile',profile,stdout=subprocess.DEVNULL)
    return release

def build():
    package = state/'build.zip'
    stamp = state/'build.sha256'
    if stamp.exists():
        check(stamp.read_text()==sha+' '+digest(package),'Build checkpoint mismatch')
        return
    run('bash','scripts/test-setup.sh',cwd=src)
    run('swift','test',cwd=src)
    run('bash','scripts/package.sh',cwd=src)
    shutil.copyfile(src/'dist'/archive,package)
    stamp.write_text(sha+' '+digest(package))

def components(app):
    framework = app/'Contents/Frameworks/Sparkle.framework'
    b = framework/'Versions/B'
    return [(b/'XPCServices/Installer.xpc','org.sparkle-project.InstallerLauncher'),
            (b/'XPCServices/Downloader.xpc','org.sparkle-project.DownloaderService'),
            (b/'Autoupdate','Autoupdate'),(b/'Updater.app','org.sparkle-project.Sparkle.Updater'),
            (framework,'org.sparkle-project.Sparkle'),(app,account)]

def details(path, *args):
    return subprocess.check_output(['codesign','-d','--verbose=4',*args,path],stderr=subprocess.STDOUT,text=True)

def verify_signature(path, identifier):
    run('codesign','--verify','--strict','--all-architectures',path)
    for arch in (['arm64','x86_64'] if identifier!=account+'.dmg' else [None]):
        info = details(path,'--arch',arch) if arch else details(path)
        for field in ['Authority=Developer ID Application: ','TeamIdentifier='+team+'\n',
                      'Timestamp=','Identifier='+identifier+'\n'] + (['(runtime)'] if arch else []):
            check(field in info,f'Missing {field.strip()} in {path}')
        if arch:
            binary = info.splitlines()[0].removeprefix('Executable=')
            run('xcrun','lipo',binary,'-verify_arch','arm64','x86_64')

def entitlements(path):
    return plistlib.loads(subprocess.check_output(['codesign','-d','--entitlements','-','--xml',path]))

def verify_app(app, stapled=True):
    info = app_info(app)
    expected = plistlib.loads((src/'Resources/Info.plist').read_bytes().replace(b'@@VERSION@@',v.encode()))
    check(info==dict(expected,SUPublicEDKey=key) and info['CFBundleVersion']==v and
          info['CFBundleShortVersionString']==v and info['LSMinimumSystemVersion']=='14.0','Unexpected Info.plist')
    for resource in ['AppIcon.icns','Sparkle-LICENSE.txt','MenubarExtension-LICENSE.txt']:
        check((app/'Contents/Resources'/resource).stat().st_size,resource)
    for path, identifier in components(app):
        verify_signature(path,identifier)
    upstream, = tools.parent.glob('Sparkle.xcframework/*/Sparkle.framework/Versions/B/XPCServices/Downloader.xpc')
    check(entitlements(components(app)[1][0])==entitlements(upstream),'Downloader entitlements changed')
    run('codesign','--verify','--deep','--strict','--all-architectures',app)
    if stapled:
        run('xcrun','stapler','validate',app)
        run('spctl','--assess','--type','execute','--verbose',app)

def sign_app(tmp):
    signed = state/'submission.zip'
    stamp = state/'submission.sha256'
    app = tmp/name
    if stamp.exists():
        check(digest(signed)==stamp.read_text(),'Signed ZIP changed')
        run('ditto','-x','-k',signed,tmp)
    else:
        run('ditto','-x','-k',state/'build.zip',tmp)
        run('codesign','--verify','--deep','--strict','--all-architectures',app)
        app_info(app)
        for path,identifier in components(app):
            flags = []
            if identifier=='org.sparkle-project.DownloaderService':
                plist = tmp/'Downloader.plist'
                plist.write_bytes(plistlib.dumps(entitlements(path)))
                flags = ['--entitlements',plist]
            run('codesign','--force','--timestamp','--sign',identity,'--options','runtime',*flags,path)
        run('ditto','-c','-k','--keepParent',app,signed)
    verify_app(app,False)
    stamp.write_text(digest(signed))
    print('Verified Developer ID, secure timestamps, runtime, identifiers, entitlements and both architectures.')
    return app

def notarize(kind, upload, target):
    record = state/(kind+'.json')
    auth = ['--keychain-profile',profile]
    if not record.exists():
        result = read('xcrun','notarytool','submit',upload,*auth,'--output-format','json')
        record.write_text(result)
    uid = json.loads(record.read_text())['id']
    print(kind,uid,flush=True)
    def status():
        return json.loads(read('xcrun','notarytool','info',uid,*auth,'--output-format','json'))['status']
    result = status()
    if result=='In Progress':
        subprocess.run(['xcrun','notarytool','wait',uid,*auth,'--timeout','2h','--no-progress'])
        result = status()
    if result in ('Invalid','Rejected'):
        log = read('xcrun','notarytool','log',uid,*auth)
        (state/(kind+'-log.json')).write_text(log)
        print(json.loads(log)['issues'])
    check(result=='Accepted',f'Apple returned {result} for {uid}')
    print(kind,'Accepted',flush=True)
    if subprocess.call(['xcrun','stapler','staple',target]):
        time.sleep(20)
        run('xcrun','stapler','staple',target)
    run('xcrun','stapler','validate',target)

def extract(zipfile, folder):
    run('ditto','-x','-k',zipfile,folder)
    app = folder/name
    verify_app(app)
    return app

def verify_dmg(dmg, app, tmp):
    verify_signature(dmg,account+'.dmg')
    run('xcrun','stapler','validate',dmg)
    run('spctl','--assess','--type','open','--context','context:primary-signature','--verbose',dmg)
    run('hdiutil','verify','-quiet',dmg)
    mount = tmp/'mounted'
    mount.mkdir()
    installed = tmp/'installed'/name
    try:
        run('hdiutil','attach','-readonly','-nobrowse','-mountpoint',mount,dmg)
        check(os.readlink(mount/'Applications')=='/Applications','Missing Applications shortcut')
        run('ditto',mount/name,installed)
    finally:
        if mount.is_mount() and subprocess.call(['hdiutil','detach',mount]):
            run('hdiutil','detach','-force',mount)
    check(not mount.is_mount(),'Failed to eject')
    verify_app(installed)
    run('diff','-qr',app,installed)

def package(tmp,app):
    zipfile = out/archive
    if not zipfile.exists():
        notarize('app',state/'submission.zip',app)
        run('ditto','-c','-k','--keepParent',app,tmp/archive)
        extract(tmp/archive,tmp/'extracted')
        shutil.move(tmp/archive,zipfile)
    else:
        app = extract(zipfile,tmp/'extracted')
    dmg = state/image
    if not (out/image).exists():
        if not dmg.exists():
            payload = tmp/'payload'
            payload.mkdir()
            run('ditto',app,payload/name)
            (payload/'Applications').symlink_to('/Applications')
            run('hdiutil','create','-volname','Menubar Extension','-fs','HFS+','-format','UDZO',
                '-srcfolder',payload,tmp/image)
            run('codesign','--force','--timestamp','--sign',identity,'--identifier',account+'.dmg',tmp/image)
            verify_signature(tmp/image,account+'.dmg')
            shutil.move(tmp/image,dmg)
        shutil.copyfile(dmg,tmp/'staple.dmg')
        notarize('dmg',dmg,tmp/'staple.dmg')
        shutil.move(tmp/'staple.dmg',out/image)
    verify_dmg(out/image,app,tmp)

def interrupted(*_):
    raise SystemExit('Interrupted')

def sparkle(folder):
    feed = folder/'appcast.xml'
    run(tools/'sign_update','--account',account,'--verify',feed)
    ns = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
    channel, = ET.parse(feed).findall('channel')
    item, = channel.findall('item')
    enclosure, = item.findall('.//enclosure')
    check(channel.findtext(ns+'bundleIdentifier')==account and
          item.findtext(ns+'version')==item.findtext(ns+'shortVersionString')==v and
          item.findtext('description','').strip()==(src/'RELEASE_NOTES.md').read_text().strip() and
          enclosure.get('url')==f'{base}/download/{tag}/{archive}' and
          enclosure.get('length')==str((folder/archive).stat().st_size),'Invalid appcast metadata')
    signature = enclosure.get(ns+'edSignature')
    check(signature,'Missing EdDSA signature')
    run(tools/'sign_update','--account',account,'--verify',folder/archive,signature)

def generate(tmp):
    if not (out/'appcast.xml').exists():
        folder = tmp/'feed'
        folder.mkdir()
        shutil.copyfile(out/archive,folder/archive)
        shutil.copyfile(src/'RELEASE_NOTES.md',(folder/archive).with_suffix('.md'))
        run(tools/'generate_appcast','--account',account,'--download-url-prefix',f'{base}/download/{tag}/',
            '--maximum-deltas','0','--embed-release-notes','-o',folder/'appcast.xml',folder)
        sparkle(folder)
        shutil.move(folder/'appcast.xml',out/'appcast.xml')
    sparkle(out)
    sums = out/'SHA256SUMS'
    manifest = ''.join(f'{digest(out/file)}  {file}\n' for file in assets)
    if sums.exists():
        check(sums.read_text()==manifest,'Final artifacts changed')
    else:
        sums.write_text(manifest)
    print(manifest,flush=True)
    for file in ['build.zip','submission.zip',image]:
        (state/file).unlink(missing_ok=True)

def verify(folder):
    sparkle(folder)
    with tempfile.TemporaryDirectory(dir=state) as work:
        tmp = Path(work)
        app = extract(folder/archive,tmp/'check')
        verify_dmg(folder/image,app,tmp)

def compare(folder):
    for file in assets:
        run('cmp',out/file,folder/file)
    run('shasum','-a','256','-c',out/'SHA256SUMS',cwd=folder)

def draft(tmp):
    notes = (src/'RELEASE_NOTES.md').read_text()
    metadata = dict(tag_name=tag, target_commitish=sha, name=tag, body=notes, draft=True, prerelease=False)

    def snapshot(release):
        check(release and all(release[k]==value for k,value in metadata.items() if k!='body')
              and release['body'].strip()==notes.strip(),'Unexpected draft metadata')
        files = {}
        for asset in release['assets']:
            file = asset['name']
            check(file in assets and file not in files and asset['state']=='uploaded'
                  and asset['size']==(out/file).stat().st_size
                  and asset.get('digest') in (None,'sha256:'+digest(out/file)),'Unexpected draft asset '+file)
            files[file]=asset['id']
        return files

    release = remote()
    if not release:
        check(not (state/'draft').exists(),'Recorded draft is missing')
        result = run('gh','api','repos/'+repo+'/releases','--method','POST','--input','-',
                     input=json.dumps(metadata),text=True,stdout=subprocess.PIPE)
        release = json.loads(result.stdout)
        (state/'draft').write_text(str(release['id']))
    files = snapshot(release)
    for file in assets:
        if file not in files:
            run('gh','release','upload',tag,out/file,'--repo',repo)
    files = snapshot(remote())
    check(sorted(files)==sorted(assets),'Draft upload incomplete')
    downloaded = tmp/'draft'
    downloaded.mkdir()
    for file,asset_id in files.items():
        with (downloaded/file).open('wb') as dest:
            run('gh','api',f'repos/{repo}/releases/assets/{asset_id}','-H','Accept: application/octet-stream',stdout=dest)
    compare(downloaded)
    check(snapshot(remote())==files,'Draft changed during verification')
    print('Verified draft and downloaded assets.',flush=True)
    if stage!='draft':
        run('gh','release','edit',tag,'--repo',repo,'--draft=false','--latest')

def public(tmp):
    check(api('releases/latest','--jq','.tag_name')==tag and api('commits/'+tag,'--jq','.sha')==sha,
          'Unexpected latest release or tag')
    downloaded = tmp/'public'
    downloaded.mkdir()
    def download(url, dest):
        run('curl','-q','-fsSL','--proto','=https','--retry','4','--retry-all-errors','--max-time','90',
            url,'-o',dest)
    download(base+'/tag/'+tag,os.devnull)
    for file in assets:
        download(f'{base}/download/{tag}/{file}',downloaded/file)
    download(base+'/latest/download/appcast.xml',tmp/'latest.xml')
    run('cmp',tmp/'latest.xml',downloaded/'appcast.xml')
    existing = (out/'SHA256SUMS').exists()
    if existing:
        compare(downloaded)
    verify(downloaded)
    if not existing:
        for file in assets:
            check(not (out/file).exists() or digest(out/file)==digest(downloaded/file),'Local file differs')
        for file in assets:
            if not (out/file).exists():
                shutil.copyfile(downloaded/file,out/file)
        generate(tmp)
    print('Verified public release',base+'/tag/'+tag)

def main(tmp):
    release = preflight(tmp)
    if release and not release['draft']:
        public(tmp)
        return
    check(args.stage!='public','Not published')
    if stage=='preflight':
        return
    if not (out/'SHA256SUMS').exists():
        build()
        if stage=='build':
            return
        app = sign_app(tmp)
        if stage=='sign':
            return
        package(tmp,app)
        if stage=='notarize':
            return
    else:
        verify(out)
    generate(tmp)
    if stage in ('draft','publish','public'):
        draft(tmp)
        if stage!='draft':
            public(tmp)

if __name__=='__main__':
    for sig in (signal.SIGHUP,signal.SIGTERM,signal.SIGINT):
        signal.signal(sig,interrupted)
    with tempfile.TemporaryDirectory(dir=state) as folder:
        main(Path(folder))
