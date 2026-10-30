import gzip, hashlib, os, subprocess, sys, tempfile
import xml.etree.ElementTree as ET

gdir, outdir, base = sys.argv[1:4]
real = sorted(f for f in os.listdir(gdir) if f.startswith("p34-"))
fake = ["f09-fake-1.2.1.cab", "f09-fake-1.2.3.cab", "f09-fake-1.2.4.cab", "f09-fake-1.2.5.cab"]
variants = {"m1": real + fake[:2], "m2": real + fake[:3], "m3": real + fake, "hw": real}


def decorate(cab):
    d = tempfile.mkdtemp()
    subprocess.check_call(["gcab", "-x", "-C", d, os.path.join(gdir, cab)], stdout=subprocess.DEVNULL)
    root = ET.parse(d + "/firmware.metainfo.xml").getroot()
    rel = root.find("releases/release")
    data = open(os.path.join(gdir, cab), "rb").read()
    fw = open(d + "/firmware.bin", "rb").read()
    desc = rel.find("description")
    new = ET.Element("release", dict(rel.attrib))
    ET.SubElement(new, "location").text = base + "/" + cab
    for t in ("sha1", "sha256"):
        c = ET.SubElement(new, "checksum", {"type": t, "filename": cab, "target": "container"})
        c.text = hashlib.new(t, data).hexdigest()
    c = ET.SubElement(new, "checksum", {"type": "sha256", "filename": "firmware.bin", "target": "content"})
    c.text = hashlib.sha256(fw).hexdigest()
    ET.SubElement(new, "size", {"type": "installed"}).text = str(len(fw))
    ET.SubElement(new, "size", {"type": "download"}).text = str(len(data))
    if desc is not None:
        new.append(desc)
    return root, new


for name, cabs in variants.items():
    comps = {}
    for cab in cabs:
        root, rel = decorate(cab)
        cid = root.findtext("id")
        if cid not in comps:
            for r in root.findall("releases/release"):
                root.find("releases").remove(r)
            comps[cid] = root
        comps[cid].find("releases").append(rel)
    top = ET.Element("components", {"origin": "p34-f09-test", "version": "0.9"})
    for cid in sorted(comps):
        top.append(comps[cid])
    ET.indent(top)
    xml = ET.tostring(top, encoding="utf-8", xml_declaration=True)
    with open(os.path.join(outdir, name + ".xml.gz"), "wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as gz:
            gz.write(xml)
    open(os.path.join(outdir, name + ".xml"), "wb").write(xml)

# tampered copy of m1: the L2 GUID is retargeted to the L3 GUID, nothing else changes
g2 = b"7ea0761a-9e0c-5879-b808-e8d9b8beafae"
g3 = b"9a0bece0-69e7-5489-a218-6645fb94f72d"
x = open(os.path.join(outdir, "m1.xml"), "rb").read()
assert x.count(g2) == 1 and x.count(g3) == 1
t = x.replace(g2, g3)
with open(os.path.join(outdir, "m1-tamper.xml.gz"), "wb") as raw:
    with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as gz:
        gz.write(t)
