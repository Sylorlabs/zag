"""Generate aborting stubs for loader symbols unused during device discovery."""
import re
import sys
from pathlib import Path
runtime, *mocks = map(Path, sys.argv[1:])
names = re.findall(r'vk_api_symbol\(ctx,"(vk\w+)"', runtime.read_text())
implemented = set()
for mock in mocks:
    implemented.update(re.findall(r'\b(vk\w+)\s*\(', mock.read_text()))
assert len(names) == 45 and len(set(names)) == 45
print("#include <stdlib.h>")
for name in names:
    if name not in implemented:
        print(f'void {name}(void) {{ abort(); }}')
