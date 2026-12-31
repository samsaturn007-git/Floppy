"""Build and audit a local unsigned Windows 11 package fixture for the x64 command."""
import base64
import hashlib
from pathlib import Path
import struct
import uuid
from xml.etree import ElementTree as xml
from zipfile import ZipFile, ZipInfo, ZIP_STORED

files = {"AppxManifest.xml": Path("native/AppxManifest.xml").read_bytes(),
         "FloppyCommand.dll": Path("build/FloppyCommand.dll").read_bytes(),
         "Icon.png": Path("artwork/icon.png").read_bytes()}
dest = Path("build/Explorer-layout.msix")
manifest = xml.fromstring(files["AppxManifest.xml"])
cls = manifest.find(".//{*}Class")
assert manifest.find("{*}Identity").get("ProcessorArchitecture") == "x64"
assert cls.get("Path") == "FloppyCommand.dll"
assert {v.get("Clsid") for v in manifest.findall(".//{*}Verb")} == {cls.get("Id")}
assert {v.get("Type") for v in manifest.findall(".//{*}ItemType")} == {"*", "Directory"}
dll = files[cls.get("Path")]
assert struct.unpack_from("<H", dll, struct.unpack_from("<I", dll, 60)[0] + 4)[0] == 0x8664
assert all(x in dll for x in [uuid.UUID(cls.get("Id")).bytes_le, b"DllCanUnloadNow", b"DllGetClassObject"])
types = xml.Element("Types", xmlns="http://schemas.openxmlformats.org/package/2006/content-types")
for ext, mime in [("dll", "application/octet-stream"), ("png", "image/png")]:
    xml.SubElement(types, "Default", Extension=ext, ContentType=mime)
for stem, kind in [("Manifest", "manifest"), ("BlockMap", "blockmap")]:
    xml.SubElement(types, "Override", PartName=f"/Appx{stem}.xml",
                   ContentType=f"application/vnd.ms-appx.{kind}+xml")
blockmap = xml.Element("BlockMap", xmlns="http://schemas.microsoft.com/appx/2010/blockmap",
                       HashMethod="http://www.w3.org/2001/04/xmlenc#sha256")
for name, data in files.items():
    entry = xml.SubElement(blockmap, "File", Name=name, Size=str(len(data)), LfhSize=str(30 + len(name)))
    for pos in range(0, len(data), 65536):
        digest = hashlib.sha256(data[pos:pos + 65536]).digest()
        xml.SubElement(entry, "Block", Hash=base64.b64encode(digest).decode())
files["AppxBlockMap.xml"] = xml.tostring(blockmap, encoding="utf-8", xml_declaration=True)
files["[Content_Types].xml"] = xml.tostring(types, encoding="utf-8", xml_declaration=True)
with ZipFile(dest, "w") as package:
    for name, data in files.items():
        info = ZipInfo(name)
        info.create_system = 0
        info.external_attr = 0x20
        package.writestr(info, data, compress_type=ZIP_STORED)
with ZipFile(dest) as package:
    assert not package.testzip() and len(package.infolist()) == 5
    for entry in xml.fromstring(package.read("AppxBlockMap.xml")):
        meta = package.getinfo(entry.get("Name"))
        assert meta.file_size == int(entry.get("Size"))
        with package.open(meta) as f:
            assert package.fp.tell() == meta.header_offset + int(entry.get("LfhSize"))
            for block in entry:
                assert base64.b64decode(block.get("Hash")) == hashlib.sha256(f.read(65536)).digest()
            assert not f.read(1)
print("PASS Explorer class, file/folder verbs, x64 DLL, package layout and block hashes (unsigned fixture)")
