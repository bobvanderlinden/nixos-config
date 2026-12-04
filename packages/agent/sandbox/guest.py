import fcntl
import json
import os
import struct
import sys
import termios
from pathlib import Path


session = json.loads(Path('/run/agent-session/session.json').read_text())
columns, rows = session['terminalSize']
fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack('HHHH', rows, columns, 0, 0))
os.chdir(Path.home() / 'project' / session['directory'])
pi = sys.argv[1]
os.execv(pi, [pi, *session['arguments']])
