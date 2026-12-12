import re, json, sys, os
HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, '..', '..', 'Sources', 'DeviceLab', 'Services', 'WebScripts.swift')).read()
def literals(s):
    out = []
    for m in re.finditer(r'"""\n(.*?)\n([ \t]*)"""', s, re.S):
        body, indent = m.group(1), m.group(2)
        lines = [l[len(indent):] if l.startswith(indent) else l.lstrip() for l in body.split('\n')]
        out.append('\n'.join(lines))
    return out
lits = literals(src)
location_part, shim, error_capture, metrics, network = lits[0], lits[1], lits[2], lits[3], lits[4]
vals = {
 r'\(loc.latitude)': '35.6762', r'\(loc.longitude)': '139.6503', r'\(loc.accuracyMeters)': '30.0',
 r'\(jsString(loc.timeZoneID))': '"Asia/Tokyo"', r'\(jsString(loc.language))': '"ja-JP"', r'\(jsString(baseLang))': '"ja"',
 r'\(config.spec.devicePixelRatio)': '3.75', r'\(Int(vp.width))': '384', r'\(Int(vp.height))': '832',
 r'\(jsString(config.spec.manufacturer + " " + config.spec.model))': '"Samsung Galaxy S25 Ultra"',
 r'\(config.locationEnabled)': 'true',
 r'\(config.identitySimulationOn)': 'true', r'\(hostList)': '["shop.example.com"]',
 r'\(jsString(landscape ? "landscape-primary" : "portrait-primary"))': '"portrait-primary"', r'\(landscape ? 90 : 0)': '0',
 r"""\(config.sendsGPC ? "def(Navigator.prototype, 'globalPrivacyControl', () => true);" : "")""": '',
 r'\(jsString(config.acceptLanguage ?? loc.language))': '"ja-JP,ja;q=0.9"',
 r'\(jsString(config.spec.platform == .iOS ? "iPhone" : "Linux armv81"))': '"Linux armv81"',
 r'\(jsString(config.spec.platform == .iOS ? "Apple Computer, Inc." : "Google Inc."))': '"Google Inc."',
}
# The scope rule is kept in DeviceIdentity.swift, next to the app's own rule.
identity = open(os.path.join(HERE, '..', '..', 'Sources', 'DeviceLab', 'Models', 'DeviceIdentity.swift')).read()
vals[r'\(IdentityScope.scriptRule)'] = re.search(r'static let scriptRule = """\n(.*?)\n    """', identity, re.S).group(1)
for k, v in vals.items():
    location_part = location_part.replace(k, v); shim = shim.replace(k, v)
shim = shim.replace(r'\(locationPart)', location_part)
error_capture = error_capture.replace(r'\(messageHandlerName)', 'deviceLab')
os.makedirs(os.path.join(HERE, 'build'), exist_ok=True)
for name, text in [('shim', shim), ('errors', error_capture), ('metrics', metrics), ('network', network)]:
    if re.search(r'(?<!\\)\\\(', text): print("UNREPLACED interpolation in", name, "(skipped)"); continue
    text = text.replace('\\\\', '\\')   # Swift string escape: \\ is one backslash
    open(os.path.join(HERE, 'build', name + '.js'), 'w').write(text)
print('extracted', len(lits), 'literals')
