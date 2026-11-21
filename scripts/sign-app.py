#!/usr/bin/env python3
"""Ad-hoc builds support mapping imports; topology builds need an Apple profile."""
import datetime, os, pathlib, plistlib, subprocess, sys, tempfile

app=pathlib.Path(sys.argv[1]); base=pathlib.Path(sys.argv[2])
identity=os.environ.get('NETSCOPE_SIGN_IDENTITY','-')
profile=os.environ.get('NETSCOPE_PROVISIONING_PROFILE')
entitlements=plistlib.loads(base.read_bytes())
flags=[]
if profile:
    if identity == '-': sys.exit('A topology provisioning profile requires NETSCOPE_SIGN_IDENTITY; ad-hoc signing cannot authorize it.')
    raw=subprocess.check_output(['security','cms','-D','-i',profile])
    info=plistlib.loads(raw); grants=info.get('Entitlements',{})
    capability='com.apple.developer.networking.topology-observation'
    if grants.get(capability) is not True: sys.exit('The profile does not authorize Network Topology Observation.')
    if 'OSX' not in info.get('Platform',[]): sys.exit('A macOS provisioning profile is required.')
    expiry=info.get('ExpirationDate')
    if not expiry or expiry <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None): sys.exit('The provisioning profile has expired.')
    bundle=plistlib.loads((app/'Contents/Info.plist').read_bytes())['CFBundleIdentifier']
    prefixes=info.get('ApplicationIdentifierPrefix',[])
    key=next((k for k in ['com.apple.application-identifier','application-identifier'] if k in grants),None)
    expected=prefixes[0]+'.'+bundle if prefixes else ''
    grant=grants.get(key,'')
    if not expected or not (grant==expected or (grant.endswith('.*') and expected.startswith(grant[:-1]))):
        sys.exit('The provisioning profile does not match this bundle identifier.')
    entitlements[capability]=True;entitlements[key]=expected
    if grants.get('com.apple.developer.team-identifier'):
        entitlements['com.apple.developer.team-identifier']=grants['com.apple.developer.team-identifier']
    (app/'Contents/embedded.provisionprofile').write_bytes(pathlib.Path(profile).read_bytes())
    flags=['--options','runtime']
else:
    print('No topology profile: macOS 27 automatic MAC access remains restricted; mapping import is available.')
with tempfile.TemporaryDirectory(prefix='netscope-sign-') as folder:
    path=pathlib.Path(folder)/'Entitlements.plist';path.write_bytes(plistlib.dumps(entitlements))
    subprocess.run(['codesign','--force','--sign',identity,'--identifier','org.netscope.desktop',*flags,'--entitlements',str(path),str(app)],check=True)
subprocess.run(['codesign','--verify','--strict',str(app)],check=True)
