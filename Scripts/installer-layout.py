#!/usr/bin/env python3
"""Write the Finder window directly on the mounted image, without automating Finder."""
import sys
from pathlib import Path
from ds_store import DSStore
from mac_alias import Alias

root = Path(sys.argv[1])
picture = root / ".background" / "Install.tiff"
icons = {"Floppy.app": (176, 254), "Applications": (504, 254)}
bounds = "{{240, 140}, {680, 460}}"

if sys.argv[2] == "write":
    with DSStore.open(str(root / ".DS_Store"), "w+") as store:
        folder = store["."]
        folder["vSrn"] = ("long", 1)
        folder["icvl"] = (b"type", b"icnv")
        folder["bwsp"] = dict(WindowBounds=bounds, ShowSidebar=False, ShowToolbar=False,
                              ShowStatusBar=False, ShowPathbar=False, ShowTabView=False,
                              ContainerShowSidebar=False, PreviewPaneVisibility=False)
        folder["icvp"] = dict(viewOptionsVersion=1, arrangeBy="none", iconSize=100.0,
                              textSize=14.0, gridSpacing=100.0, gridOffsetX=0.0, gridOffsetY=0.0,
                              showIconPreview=True, showItemInfo=False, labelOnBottom=True,
                              backgroundColorRed=0.02, backgroundColorGreen=0.14, backgroundColorBlue=0.11,
                              scrollPositionX=0.0, scrollPositionY=0.0, backgroundType=2, backgroundImageAlias=Alias.for_file(str(picture)).to_bytes())
        for name, point in icons.items():
            store[name]["Iloc"] = point
elif sys.argv[2] == "verify":
    with DSStore.open(str(root / ".DS_Store"), "r") as store:
        if (store["."]["bwsp"]["WindowBounds"] != bounds or
            not store["."]["icvp"]["backgroundImageAlias"] or not picture.is_file() or
            any(store[name]["Iloc"] != point for name, point in icons.items())):
            raise SystemExit("Incorrect installer layout")
else:
    raise SystemExit("Expected write or verify")
