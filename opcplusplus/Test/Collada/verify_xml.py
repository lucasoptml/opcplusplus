"""Compare the ordered XML trees independently of the generated C++ reader."""
import itertools
import re
import struct
import xml.etree.ElementTree as ET


def tokens(text):
    # Bound temporary storage even for a single multi-million-value text node.
    for match in re.finditer(r"\S+", text):
        yield match.group()


def events(path):
    for event, node in ET.iterparse(path, events=("start", "end")):
        if event == "start":
            attrs = dict(node.attrib)
            if node.tag == "{http://www.collada.org/2005/11/COLLADASchema}animation_clip":
                # Only these two attributes are binary32. Keep IDs and URIs exact.
                for key in ("start", "end"):
                    if key in attrs:
                        attrs[key] = struct.pack("<f", float(attrs[key]))
            yield event, node.tag, attrs, ""
        else:
            yield event, node.tag, {}, node.text or ""
            if node.tail and node.tail.strip():
                raise ValueError(f"unexpected mixed content after {node.tag}")
            node.clear()


def compare_xml(source, output):
    elements = 0
    for a, b in itertools.zip_longest(events(source), events(output)):
        if a is None or b is None or a[:3] != b[:3]:
            raise ValueError(f"element or attribute difference after {elements} elements")
        if a[0] == "start":
            elements += 1
            continue
        if a[3] == b[3]:
            continue
        for i, (x, y) in enumerate(itertools.zip_longest(tokens(a[3]), tokens(b[3]))):
            if x == y:
                continue
            if x is None or y is None:
                raise ValueError(f"changed token count in {a[1]}")
            # The model uses signed integer indices and IEEE binary32 measurements.
            if re.fullmatch(r"[+-]?\d+", x) and re.fullmatch(r"[+-]?\d+", y):
                equal = int(x) == int(y)
            else:
                equal = struct.pack("<f", float(x)) == struct.pack("<f", float(y))
            if not equal:
                raise ValueError(f"{a[1]} token {i} changed from {x} to {y}")
    return elements
