"""Read Unity's length-prefixed bundle version, ignoring earlier numeric metadata."""
import re
import sys
from pathlib import Path


def game_version(data):
    # The last numeric version before the player Unity version is the game.
    version = None
    for match in re.finditer(rb'[0-9]+(?:\.[0-9]+){1,3}(?:[abfp][0-9]+)?', data):
        pos = match.start()
        value = match.group()
        if pos < 4 or int.from_bytes(data[pos-4:pos], 'little') != len(value):
            continue
        if re.search(rb'[abfp]', value):
            if version:
                return version.decode('ascii')
        else:
            version = value
    raise ValueError('No bundle version before Unity version')


if __name__ == '__main__':
    print(game_version(Path(sys.argv[1]).read_bytes()))
