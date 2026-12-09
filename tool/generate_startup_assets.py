"""Generate native launch assets from the same artwork as the launcher icon."""
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

root = pathlib.Path(__file__).resolve().parents[1]
res = root / 'android/app/src/main/res'
android = '{http://schemas.android.com/apk/res/android}'
mark = ET.parse(root / 'assets/branding/jnext-mark.svg').getroot()[0].attrib['d']
assert mark.startswith('M') and mark.endswith('Z')
assert set(re.findall(r'[A-Za-z]', mark)) <= {'M', 'L', 'Z'}, 'Flutter fallback requires polygon artwork'
points = [float(n) for n in re.findall(r'-?\d+(?:\.\d+)?', mark)]
assert len(points) >= 6 and len(points) % 2 == 0
assert all((x - 54) ** 2 + (y - 54) ** 2 < 54 ** 2
           for x, y in zip(points[::2], points[1::2])), 'Mark exceeds the icon safe area'
group = 'android:translateX="54" android:translateY="54" android:scaleX="1.1111111" android:scaleY="1.1111111" android:pivotX="54" android:pivotY="54"'
header = '<vector xmlns:android="http://schemas.android.com/apk/res/android" xmlns:aapt="http://schemas.android.com/aapt" android:width="288dp" android:height="288dp" android:viewportWidth="216" android:viewportHeight="216">'
outputs = {
    'values/jnext_mark.xml': '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <!-- Generated from assets/branding/jnext-mark.svg. -->\n    <string name="jnext_mark_path" translatable="false">' + mark + '</string>\n</resources>\n',
}
for dark in [False, True]:
    suffix = '_dark' if dark else ''
    gradient = ET.parse(res / f'drawable/jnext_launcher_background{suffix}.xml').getroot()[0]
    top = gradient.attrib[android + 'startColor']
    bottom = gradient.attrib[android + 'endColor']
    ink = '@color/jnext_primary' if dark else '@android:color/white'
    outputs[f'drawable{"-night" if dark else ""}/jnext_splash_start.xml'] = f'''{header}
    <group {group}>
        <path android:pathData="M54,0 A54,54 0,1 1,54,108 A54,54 0,1 1,54,0 Z">
            <aapt:attr name="android:fillColor">
                <gradient android:startX="0" android:startY="0" android:endX="0" android:endY="108" android:startColor="{top}" android:endColor="{bottom}" />
            </aapt:attr>
        </path>
        <path android:fillColor="{ink}" android:pathData="@string/jnext_mark_path" />
    </group>
</vector>
'''
for name, content in outputs.items():
    file = res / name
    if '--check' in sys.argv:
        assert file.read_text() == content, f'Regenerate stale launch asset: {name}'
    else:
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(content)
print('Native launch artwork matches the approved launcher mark.')

# The fallback uses the same final polygon, without an SVG runtime dependency.
dart = root / 'lib/shared/widgets/launch_mark_points.dart'
content = "// Generated from assets/branding/jnext-mark.svg by tool/generate_startup_assets.py.\nimport 'package:material_ui/material_ui.dart';\n\nconst launchMarkPoints = <Offset>[\n"
content += ''.join(f'  Offset({x}, {y}),\n' for x, y in zip(points[::2], points[1::2]))
content += '];\n'
if '--check' in sys.argv:
    assert dart.read_text() == content, 'Regenerate stale Flutter launch mark'
else:
    dart.write_text(content)
