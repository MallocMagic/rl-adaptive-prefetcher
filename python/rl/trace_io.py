"""Read a trace file: one record per line, 'type stream byte_addr line'."""


def load(path):
    with open(path) as f:
        for text in f:
            if text.startswith('#') or not text.strip():
                continue
            kind, stream, addr, line = text.split()
            yield kind, int(stream), int(addr, 16), int(line)
