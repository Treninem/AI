"""Verify exact initial Godot 4.7.1 cold-scan diagnostic, never waive later errors."""
import re, sys
from pathlib import Path

PRELOAD = [
    ('assets/ui/caption/minimize.png', 'MINIMIZE_ICON'),
    ('assets/ui/caption/maximize.png', 'MAXIMIZE_ICON'),
    ('assets/ui/caption/restore.png', 'RESTORE_ICON'),
    ('assets/ui/caption/close.png', 'CLOSE_ICON'),
    ('assets/ui/caption/sidebar-collapse.svg', 'SIDEBAR_COLLAPSE'),
    ('assets/fonts/settings/Jura-500.ttf', None),
    ('assets/fonts/settings/Jura-700.ttf', None),
    ('assets/ui/caption/account-owner-clear.png', None),
    ('assets/ui/caption/account-up.svg', None),
]
KNOWN = []
for path, constant in PRELOAD:
    KNOWN.append(f'SCRIPT ERROR: Parse Error: Preload file "res://{path}" has no resource loaders (unrecognized file extension).')
    if constant:
        KNOWN.append(f'SCRIPT ERROR: Parse Error: Cannot infer the type of "{constant}" constant because the value doesn\'t have a set type.')
KNOWN += [
    'SCRIPT ERROR: Parse Error: The variable type is being inferred from a Variant value, so it will be typed as Variant. (Warning treated as error.)',
    'SCRIPT ERROR: Compile Error: Failed to compile depended scripts.',
    'ERROR: Failed to load script "res://update/update_manager.gd" with error "Parse error".',
]
KNOWN_LOC = [4,4,5,5,6,6,7,7,8,8,119,120,486,492,618]
LOC = [f'at: GDScript::reload (res://scripts/trenvoq_window_chrome_preview.gd:{n})' for n in KNOWN_LOC] + [
    'at: GDScript::reload (res://update/update_manager.gd:0)',
    'at: load (modules/gdscript/gdscript_resource_format.cpp:46)',
]
MARK = re.compile(r'SCRIPT ERROR:|Parse Error:|Compile Error:|ERROR: Failed to load script', re.I)
ANSI = re.compile(r'\x1b\[[0-9;]*m')

def classify(text: str, phase: str) -> str:
    lines = [ANSI.sub('', line).strip() for line in text.splitlines()]
    errors = [(i, s) for i, s in enumerate(lines) if MARK.search(s)]
    if not errors:
        return 'clean'
    if phase != 'cold' or [s for _, s in errors] != KNOWN:
        raise ValueError('unexpected script errors')
    if any(i+1 >= len(lines) or lines[i+1] != loc for (i,_),loc in zip(errors,LOC)):
        raise ValueError('unexpected script error locations')
    # Known failures must all occur during first scan, before reimport completes.
    start = [i for i,s in enumerate(lines) if 'first_scan_filesystem' in s and 'Creating autoload scripts' in s]
    end = [i for i,s in enumerate(lines) if 'first_scan_filesystem' in s and '[ DONE ]' in s]
    if len(start)!=1 or len(end)!=1 or not start[0]<errors[0][0]<errors[-1][0]<end[0]:
        raise ValueError('known errors occurred outside cold autoload scan')
    return 'known_cold_scan_only'

if __name__ == '__main__':
    if len(sys.argv)!=3 or sys.argv[1] not in ('cold','strict'):
        sys.exit(2)
    try:
        p=Path(sys.argv[2]); data=p.read_bytes()
        if len(data)>=16*1024*1024: raise ValueError('oversize')
        result=classify(data.decode('utf-8-sig',errors='strict'),sys.argv[1])
    except (OSError,ValueError,UnicodeError):
        print('M3870_IMPORT_GATE_REFUSED'); sys.exit(1)
    print('M3870_IMPORT_GATE '+result)
